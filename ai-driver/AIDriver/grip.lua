-- Passive, causal estimator. All quantities in SI except indicated channels.
-- No simulator objects, control outputs, lap memory or persistent calibration.
local G={}
local abs,min,max=math.abs,math.min,math.max
local function finite(x)
  return type(x)=='number' and x==x and abs(x)<1e12
end
G.finite=finite
function G.new()
  return {history={},events=0,clock=nil}
end

local function axle(w,k,v)
  local load,stress,spin,lock=0,0,0,0
  for i=k,k+1 do
    local a=w[i]
    if not a or not finite(a.load) or a.load<0 or not finite(a.nd) or not finite(a.ratio)
      or not finite(a.omega) or not finite(a.radius) or a.radius<.1 or a.radius>1
      or not finite(a.surface) or a.surface<=0 then return nil,'missing' end
    if a.load<150 then return nil,'unloaded' end
    load=load+a.load
    stress=stress+a.load*abs(a.nd)
    -- Treat angular-speed units as provisional until checked against a rolling wheel.
    -- Do not infer longitudinal direction from the sign of CSP slipRatio.
    local delta=(abs(a.omega)*a.radius-v)/v
    if abs(a.ratio)>.06 then
      spin=max(spin,delta)
      lock=max(lock,-delta)
    end
  end
  return {load=load,stress=stress/load,spin=spin,lock=lock}
end

local function invalid(m,r,why)
  m.window=nil
  if why~='pedal' and why~='combined' then m.released=nil end
  r.reason=why
  return r
end
local function bucket(x)
  return table.concat({x.gear,math.floor(x.v/8),math.floor(x.brake*10+.5),
    x.tcMode,x.absMode,x.compound,math.floor(x.grip*50+.5)},'/')
end
-- One vote per separate braking event. No measurements from this event
-- enter the prediction, including its earlier stable windows.
local function predict(m,x,r)
  local samples=m.history[bucket(x)] or {}
  local low,high,count=math.huge,0,0
  for _,s in ipairs(samples) do
    if s.id<m.events and abs(s.temp-x.temp)<6 and abs(s.pedal-x.brake)<.04
      and abs(s.surface-x.surface)<.02 and abs(s.v-x.v)<5 then
      count=count+1
      low,high=min(low,s.decel),max(high,s.decel)
    end
  end
  r.support=count
  if count>=2 and high-low<max(1.25,low*.28) then
    r.lo,r.hi=low,high
    r.v200=max(0,x.v-.1*(low+high))
    -- Distance for a 0.2 s hold, not a claim about maximum braking or the full stop.
    r.m200=x.v*.2-.01*(low+high)
  end
end

function G.step(m,x)
  local r={reason='observe'}
  if not finite(x.ms) then m.clock,m.cleanSince=nil,nil return invalid(m,r,'clock') end
  local dt=m.clock and (x.ms-m.clock)/1000
  m.clock=x.ms
  if not dt or dt<=0 or dt>.075 or not finite(x.dt) or x.dt<=0 or x.dt>.075 then
    m.cleanSince=nil
    return invalid(m,r,'gap')
  end
  if x.exclude then m.cleanSince=nil return invalid(m,r,x.exclude) end
  if not finite(x.v) or x.v<8 or x.v>150 then m.cleanSince=nil return invalid(m,r,'speed') end
  for _,k in ipairs({'gear','gas','brake','gasCmd','brakeCmd','latG','longG','yaw','grip',
      'tcMode','absMode','compound'}) do
    if not finite(x[k]) then return invalid(m,r,'missing') end
  end
  local f,ef=axle(x.w,1,x.v)
  local b,eb=axle(x.w,3,x.v)
  r.front,r.rear=f,b
  if not f or not b then return invalid(m,r,ef or eb) end
  r.lock=max(f.lock,b.lock)
  r.spin=x.drive=='FWD' and f.spin or x.drive=='RWD' and b.spin or max(f.spin,b.spin)
  r.used=math.sqrt(x.latG^2+x.longG^2)
  if type(x.abs)~='boolean' or type(x.tc)~='boolean' then return invalid(m,r,'missing') end
  if x.brake<0 or x.brake>1 or x.gas<0 or x.gas>1 or x.grip<=0 or x.grip>1.2 then
    return invalid(m,r,'range')
  end
  if x.abs or x.tc then m.cleanSince=nil return invalid(m,r,x.abs and 'ABS' or 'TC') end
  if x.gear<1 or x.gear~=m.gear then
    m.gear,m.cleanSince=x.gear,nil
    return invalid(m,r,'shift')
  end
  m.cleanSince=m.cleanSince or x.ms
  if x.ms-m.cleanSince<250 then return invalid(m,r,'settling') end
  if x.brake<.04 and x.brakeCmd<.04 then
    m.released=m.released or x.ms
    if x.ms-m.released>=250 then m.armed=true end
  else m.released=nil end
  if x.brake>=.10 and m.armed then
    m.events,m.armed=m.events+1,false
    -- Retain only recent braking episodes, even after condition changes.
    for key,list in pairs(m.history) do
      while list[1] and list[1].id<m.events-32 do table.remove(list,1) end
      if #list==0 then m.history[key]=nil end
    end
  end
  if x.brake>.06 and r.lock>.10 then return invalid(m,r,'lock-risk') end
  if x.gas>.10 and r.spin>.10 then return invalid(m,r,'spin-risk') end
  if abs(x.yaw)>.13 or abs(x.latG)>.15 then return invalid(m,r,'combined') end
  if x.brake<.15 or x.gas>.025 or x.gasCmd>.025 or abs(x.brakeCmd-x.brake)>.035
    or m.events==0 then return invalid(m,r,'pedal') end
  local surface,temp=1e6,0
  for i=1,4 do
    local a=x.w[i]
    if not finite(a.temp) then return invalid(m,r,'missing') end
    surface=min(surface,a.surface)
    temp=temp+a.temp*.25
  end
  x.surface,x.temp=surface,temp
  local w=m.window
  if not w or w.id~=m.events or abs(w.pedal-x.brake)>.03 or w.mode~=bucket(x)
    or abs(w.temp-temp)>4 or abs(w.surface-surface)>.015 then
    m.window={id=m.events,ms=x.ms,v=x.v,pedal=x.brake,mode=bucket(x),temp=temp,surface=surface}
    r.reason='stabilizing'
    return r
  end
  local elapsed=(x.ms-w.ms)/1000
  if elapsed<.12 then r.reason='stabilizing' return r end
  local decel=(w.v-x.v)/elapsed
  if decel<=.5 or decel>35 or abs(abs(x.longG)*9.80665-decel)>max(1.8,.3*decel) then
    return invalid(m,r,'mismatch')
  end
  r.reason,r.decel='braking',decel
  predict(m,x,r)
  if elapsed>=.24 then
    local list=m.history[w.mode] or {}
    if #list==0 or list[#list].id~=w.id then
      w.decel=decel
      list[#list+1]=w
      if #list>8 then table.remove(list,1) end
      m.history[w.mode]=list
    end
    m.window=nil
  end
  return r
end
return G
