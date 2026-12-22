-- Self-supervised local regression. No SDK, route, frame physics or lap data.
-- A measurement is the change between two readable speed indications.
-- The action applied DURING the interval is the previous command.
local R={}
local abs,min,max,sqrt,floor=math.abs,math.min,math.max,math.sqrt,math.floor
local function finite(x) return type(x)=='number' and abs(x)<math.huge end
local function unit(x) return finite(x) and x>=0 and x<=1 end
local function key(kind,gear,bin,bend)
  -- Gear zero is the pooled braking estimate, also used by lab043.
  return kind*10000+gear*100+bin*2+bend
end

function R.new()
  return {cells={},n=0,mae=0,gaps=0}
end
function R.cut(m)
  if m.prev then m.gaps=m.gaps+1 end
  m.prev,m.window=nil,nil
end

-- Cells describe full pedal response above rolling/air losses, or total
-- in-gear coast deceleration. Effective response includes setup and grade.
local function prior(kind,v,gear,drive,braking)
  if kind==1 then return drive end
  if kind==2 then return braking end
  return .18+.00038*v*v+v/(max(1,gear)*24)
end

local function at(m,k,p)
  local r=m.cells[k]
  if not r then return p,0,0 end
  -- Shrink noisy, sparse data towards the first-principles prior.
  local var=r.m2/max(1,r.w)
  local trust=r.w/(r.w+3+var)
  return p+(r.mean-p)*trust,trust,sqrt(var)
end
local function estimate(m,kind,gear,v,turn,p)
  local bin=floor(v/12)
  local f=v/12-bin
  local a,b,c=0,0,0
  for j=0,1 do
    local w=j==0 and 1-f or f
    local k=key(kind,gear,bin+j,0)
    local x,t,s=at(m,k,p)
    local y,h,z=at(m,k+1,p)
    a=a+w*(x+turn*(y-x))
    b=b+w*(t+turn*(h-t))
    c=c+w*(s+turn*(z-s))
  end
  return a,b,c
end

-- Separate in-gear brake response only as support grows. Do not count
-- shared and gear-specific observations as independent measurements.
local function brakeAt(m,gear,v,turn,priorValue)
  local base,trust,noise=estimate(m,2,0,v,turn,priorValue)
  if gear<1 then return base,trust,noise end
  local localMean,weight,spread=estimate(m,2,gear,v,turn,base)
  return localMean,trust,noise+(spread-noise)*weight
end

-- Diagnostic only. Expose observed drive differences without mistaking an
-- unsupported gear, or an unvisited steering range, for measured power.
function R.contrast(m,kmh,gear,other,steer,drive)
  local v,turn=kmh/3.6,min(1,abs(steer)*9)
  local function compare(g,a,h,b)
    if g<1 or h<1 or g>12 or h>12 then return end
    local x,t,s=estimate(m,1,g,v,a,drive)
    local y,u,z=estimate(m,1,h,v,b,drive)
    if min(t,u)<.45 then return end
    return y-x,sqrt(s*s+z*z)
  end
  local delta,spread=compare(gear,turn,other,turn)
  local bend,noise=compare(gear,0,gear,1)
  return delta,spread,bend,noise
end

function R.predict(m,kmh,gear,steer,drive,braking)
  local v=kmh/3.6
  local turn=min(1,abs(steer)*9)
  local a,ta,sa=estimate(m,1,gear,v,turn,drive)
  local b,tb,sb=brakeAt(m,gear,v,turn,braking)
  local c,tc,sc=estimate(m,3,gear,v,turn,prior(3,v,gear))
  return a,b,c,ta,tb,tc,sa,sb,sc
end

local function update(m,k,value,w)
  if w<=0 then return end
  local r=m.cells[k]
  if not r then r={w=0,mean=value,m2=0} m.cells[k]=r end
  -- Discount stale evidence. Robust influence, no upper bound on the mean.
  local delta=value-r.mean
  if r.w>2 then w=w/sqrt(1+delta*delta/(4+r.m2/r.w)) end
  r.w=r.w*.985+w
  r.mean=r.mean+delta*w/r.w
  r.m2=r.m2*.985+w*delta*(value-r.mean)
end

local function fit(m,w,v,gear,drive,braking)
  local a=(v-w.start)/w.dt
  local speed=(v+w.start)*.5
  local pedal=w.sum/w.dt
  local load=w.turn/w.dt
  local drag=.18+.00038*speed*speed
  local k=w.kind
  local base=prior(k,speed,gear,drive,braking)
  local pred=k==2 and brakeAt(m,gear,speed,load,base) or estimate(m,k,gear,speed,load,base)
  local coast=estimate(m,3,gear,speed,load,prior(3,speed,gear))
  local sign=k==1 and 1 or -1
  local offset=k==1 and (drag*pedal+coast*(1-pedal)) or k==2 and coast or 0
  local err=abs(a-(sign*pred*pedal-offset))
  local response=sign*(a+offset)/pedal
  -- Unidentifiable (e.g. downhill coasting). Do not turn a signed
  -- acceleration into negative pedal authority.
  if response<=0 or not finite(response) then return end
  local bin=floor(speed/12)
  local f=speed/12-bin
  for j=0,1 do
    local weight=(j==0 and 1-f or f)*pedal*pedal
    local id=key(k,gear,bin+j,0)
    update(m,id,response,weight*(1-load))
    update(m,id+1,response,weight*load)
    if k==2 then
      local pooled=key(2,0,bin+j,0)
      update(m,pooled,response,weight*(1-load))
      update(m,pooled+1,response,weight*load)
    end
  end
  m.n=m.n+1
  m.mae=m.mae+(err-m.mae)/m.n
  return k,err
end

-- No general telemetry object. Invalid, stale, shifted and interrupted
-- intervals never bridge into the next sample. SI clock, integer display.
function R.push(m,time,kmh,gear,gas,brake,steer,drive,braking)
  local p=m.prev
  if not finite(time) or not finite(kmh) or kmh~=floor(kmh) or kmh<10 or kmh>600
    or not finite(gear) or gear~=floor(gear) or gear<1 or gear>12
    or not unit(gas) or not unit(brake) or gas*brake~=0 or not finite(steer) or abs(steer)>1 then
    R.cut(m) return
  end
  local dt=p and time-p.t
  if p and (dt<=0 or dt>.22 or p.gear~=gear or abs(p.kmh-kmh)>1+dt*3.6*50) then
    R.cut(m) p=nil
  end
  m.prev={t=time,kmh=kmh,gear=gear,gas=gas,brake=brake,steer=steer}
  if not p then return end
  local k=p.gas>=.45 and 1 or p.brake>=.20 and 2 or p.gas+p.brake<.015 and 3
  if not k then m.window=nil return end
  local pedal=k==1 and p.gas or k==2 and p.brake or 1
  local w=m.window
  if not w or k~=w.kind or abs(pedal-w.initial)>.16 or abs(p.steer-w.steer)>.12 then
    -- Leave one indication for actuator settling after a transition.
    m.window={kind=k,initial=pedal,steer=p.steer,start=kmh/3.6,dt=0,sum=0,turn=0}
    return
  end
  w.dt=w.dt+dt
  w.sum=w.sum+dt*pedal
  w.turn=w.turn+dt*min(1,abs(p.steer)*9)
  if w.dt<.30-1e-6 then return end
  m.window=nil
  return fit(m,w,kmh/3.6,gear,drive,braking)
end

-- Checkpoint only model statistics. Never serialize incomplete observations.
function R.encode(m)
  local ids={}
  for k in pairs(m.cells) do ids[#ids+1]=k end
  table.sort(ids)
  local parts={'dash1',tostring(m.n),tostring(m.mae),tostring(#ids)}
  for _,k in ipairs(ids) do
    local r=m.cells[k]
    parts[#parts+1]=table.concat({k,r.w,r.mean,r.m2},',')
  end
  return table.concat(parts,'|')
end
function R.decode(s)
  if type(s)~='string' or #s>100000 then return end
  local n,mae,count,body=s:match('^dash1|(%d+)|([^|]+)|(%d+)(.*)$')
  n,mae,count=tonumber(n),tonumber(mae),tonumber(count)
  if not finite(n) or not finite(mae) or mae<0 or mae>1e4 or not finite(count) or count>1400 then return end
  local m=R.new()
  m.n,m.mae=n,mae
  local seen,len=0,0
  for item in body:gmatch('|([^|]+)') do
    local key0,w,x,z=item:match('^(%d+),([^,]+),([^,]+),([^,]+)$')
    local id=tonumber(key0)
    w,x,z=tonumber(w),tonumber(x),tonumber(z)
    if not id or id<10000 or id>=40000 or m.cells[id] or not finite(w) or w<=0 or w>70
      or not finite(x) or x<=0 or x>1000 or not finite(z) or z<0 or z>1e9 then return end
    m.cells[id]={w=w,mean=x,m2=z}
    seen,len=seen+1,len+#item+1
  end
  if seen==count and len==#body then return m end
end
return R
