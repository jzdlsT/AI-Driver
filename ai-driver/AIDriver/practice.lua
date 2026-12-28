-- Session-only exploration for solo practice. An experiment changes the
-- local combined-load hypothesis, never a pedal, lap pace or speed target.
local P={}
local floor,abs,max,min=math.floor,math.abs,math.max,math.min
function P.new(length,log)
  local n=max(8,floor(length/55+.5))
  local m={n=n,width=length/n,log=log,cells={},rows={},searching=true,quiet=0}
  for i=0,n-1 do m.cells[i]={base=1,value=1,visits=0} end
  return m
end

-- Interpolate around the lap seam, also for the braking preview ahead.
function P.factor(m,s,reference)
  if not m then return 1 end
  local x=s/m.width-.5
  local i=floor(x)
  local a,b=m.cells[i%m.n],m.cells[(i+1)%m.n]
  if reference then return a.base+(b.base-a.base)*(x-i) end
  return a.value+(b.value-a.value)*(x-i)
end

-- Record only binding changes in the controller relative to a preview
-- computed on this same frame with pending proposals removed.
function P.touch(m,s)
  local x=s/m.width-.5
  local i=floor(x)
  for j=i,i+1 do
    local c=m.cells[j%m.n]
    if c.pending and (1-abs(x-j))*(c.value-c.base)>.001 then c.used=true end
  end
end

function P.sample(m,f)
  if not m or not m.searching then return end
  local i=floor(f.distance/m.width)%m.n
  if f.speed<5 then m.last=nil return end
  -- The sample immediately after wrapping can precede the official lap
  -- callback. Never append it to the start of the just-completed lap.
  if m.index and i<m.index then return end
  m.index=i
  local a=m.rows[i] or {n=0,g=0,b=0,gas=0,brake=0,need=0,steer=0}
  m.rows[i]=a
  local position=f.distance-i*m.width
  if not a.start and position<.25*m.width then a.start=f.time-position/f.speed end
  if position>.75*m.width then a.finish=f.time+(m.width-position)/f.speed end
  if f.interrupted or not f.observedGas or not f.observedBrake then m.last=nil return end
  -- Strong, settled deceleration is evidence that a driver can correct
  -- an optimistic entry. It is not a lateral grip measurement.
  local p=m.last
  if p and f.time>p.time and f.time-p.time<.16 and f.observedBrake>.45 and p.brake>.45 then
    local dec=(p.speed-f.speed)/(f.time-p.time)
    if dec>0 and dec<40 then
      m.decel=m.decel or {}
      m.decel[#m.decel+1]=dec
    end
  end
  m.last={time=f.time,speed=f.speed,brake=f.observedBrake}
  a.n=a.n+1
  a.g,a.b=a.g+f.observedGas,a.b+f.observedBrake
  a.gas,a.brake=a.gas+f.gas,a.brake+f.brake
  a.steer=a.steer+abs(f.steer)
  if f.filter=='combined' or abs(f.steer)>.025 or f.brake>.03 then
    a.need=a.need+max(f.brake,1-f.gas)
  end
end

local function reset(c)
  c.value,c.ref,c.pending,c.tries=c.base,nil,false,0
  c.used,c.wait=nil,nil
end
function P.abort(m)
  if not m then return end
  m.rows,m.tail,m.last,m.decel,m.index={},nil,nil,nil,nil
  for _,c in pairs(m.cells) do
    if c.pending then reset(c) end
  end
end

-- Charge only the nearby approach and overlapping interpolants. Keep the
-- last repeatable estimate elsewhere. The independent recovery guard handles
-- failures even at the original prior.
function P.fail(m,s)
  if not m then return end
  local i=floor(s/m.width)
  for j=-2,1 do
    local c=m.cells[(i+j)%m.n]
    if c.value>1 and not c.hold then
      c.bad=min(c.bad or c.value,c.value)
      if not c.pending then c.base=c.previous or 1 end
      if c.base>=c.bad then c.base=1 end
      c.previous=nil
    end
    reset(c)
    c.hold=true
  end
  m.log(('practice fault=%.1f cell=%d'):format(s,i))
end

-- Score the approach and following road together. The last two cells
-- wait for a real continuation after the stripe, never a fabricated wrap.
local function window(rows,i,n,nextRows)
  local r={seconds=0,g=0,b=0,gas=0,brake=0}
  for j=i,i+2 do
    local a
    if j<n then a=rows[j] elseif nextRows then a=nextRows[j-n] end
    if not a or a.n<3 or not a.start or not a.finish or a.finish<=a.start then return end
    r.seconds=r.seconds+a.finish-a.start
    for _,k in ipairs({'g','b','gas','brake'}) do r[k]=r[k]+a[k]/a.n/3 end
    if j==i then r.need,r.steer=a.need/a.n,a.steer/a.n end
  end
  return r
end

local function propose(c,r,support)
  if r.need<.035 then return false end
  -- More headroom when repeatedly lifting with little wheel angle.
  -- Information and a known failed attempt both shrink the next step.
  local step=support*(.08+.17*math.sqrt(r.need))/(1+2*r.steer+math.sqrt(c.visits)*.34)
  if c.bad then step=min(step,(c.bad-c.base)*.5) end
  if step<.01 then return false end
  c.value,c.ref,c.pending,c.tries=c.base+step,r,true,0
  c.used=false
  return true
end

function P.cross(m)
  if m.decel and #m.decel>=6 then
    table.sort(m.decel)
    local high=m.decel[math.ceil(.85*#m.decel)]
    m.support=high^4/(high^4+9.81^4)
  end
  m.decel,m.last,m.index=nil,nil,nil
  local asked,observed,better,blocked,nextCount,binding=0,0,0,0,0,0
  for i=0,m.n-1 do
    local c=m.cells[i]
    local seam=i>=m.n-2
    local r
    if seam then
      if m.tail then r=window(m.tail,i,m.n,m.rows) end
    else r=window(m.rows,i,m.n,nil) end
    if c.hold then
      c.hold=nil
      m.rows[i]=nil
    elseif seam and c.wait then
      c.wait=nil
    elseif r then
      local retry=false
      if c.pending then
        asked=asked+1
        if c.used then binding=binding+1 end
        local old=c.ref
        local dg,db=r.gas-old.gas,r.brake-old.brake
        local acted=c.used and ((abs(dg)>.008 and dg*(r.g-old.g)>0 and abs(r.g-old.g)>.006)
          or (abs(db)>.006 and db*(r.b-old.b)>0 and abs(r.b-old.b)>.004))
        local gain=(old.seconds-r.seconds)/old.seconds
        if acted then observed=observed+1 else blocked=blocked+1 end
        if acted and gain>.003 then
          c.previous,c.base=c.base,c.value
          c.visits=c.visits+1
          better=better+1
          reset(c)
        elseif acted and gain<-.008 or c.tries>=1 then
          if acted then c.bad=min(c.bad or c.value,c.value) end
          reset(c)
          retry=true -- collect the next reference back at baseline
        else
          c.tries,c.used=c.tries+1,false
          c.wait=seam
          retry=true
        end
      end
      if not retry and propose(c,r,m.support or .5) then c.wait=seam end
    elseif c.pending then
      reset(c)
    end
    if c.pending then nextCount=nextCount+1 end
  end
  m.tail,m.rows=m.rows,{}
  m.quiet=(better==0 and (asked>0 or nextCount==0)) and m.quiet+1 or 0
  if m.quiet>=3 or nextCount==0 and m.quiet>=2 then
    P.abort(m)
    m.searching=false
    nextCount=0
  end
  m.log(('practice asked=%d observed=%d faster=%d blocked=%d pending=%d binding=%d support=%.2f'):format(
    asked,observed,better,blocked,nextCount,binding,m.support or .5))
end
return P
