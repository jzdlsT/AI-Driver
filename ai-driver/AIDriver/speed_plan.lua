-- Metric response estimates and curvature-limited braking envelope.
local S={}
local min,max,sqrt,abs,floor=math.min,math.max,math.sqrt,math.abs,math.floor
local function clamp(v,a,b) return min(b,max(a,v)) end

-- This is a braking ceiling, not a cruise speed. Do not propagate a weak
-- engine's acceleration forward as a speed restriction for faster cars.
local function band(v) return floor(v/10) end
local function estimate(map,key,default)
  local r=map and map[key]
  return r and r.count>=3 and r.mean or default
end
function S.forces(cfg,v,gear)
  local power=estimate(cfg.power,(gear or 0)*100+band(v),cfg.thrust or 3.6)
  local brake=estimate(cfg.stopping,band(v),cfg.braking or 9.5)
  return power,brake
end

-- Independent windows of stable feedback. Never fit the requested pedal
-- position alone, a gear change, a slide, assisted recovery or a human input.
function S.observe(d,c,dt,cfg)
  local mode
  if c.gear and c.gear>0 and c.v>9 and dt<=.06 and not d.finishing and not c.pit
    and not c.override and not d.changed and c.out==0 and c.grip>=.95 and c.spin<.11
    and (c.lockSlip or 0)<.11 and c.slip<1.15 and abs(d.error)<1
    and abs(d.steer)<.04 and c.actualGas and c.actualBrake then
    if d.gas>.97 and c.actualGas>.95 and c.actualBrake<.02 then mode='power'
    elseif d.brake>=.20 and c.actualBrake>=.20 and abs(d.brake-c.actualBrake)<.06
      and c.actualGas<.02 and d.gas==0 then mode='stopping' end
  end
  if not mode then d.window=nil return end
  local w=d.window
  if not w or w.mode~=mode or w.gear~=c.gear or band(c.v)~=band(w.v)
    or abs(w.pedal-c.actualBrake)>.04 then
    d.window={mode=mode,gear=c.gear,v=c.v,pedal=c.actualBrake,dt=0,area=0}
    return
  end
  w.dt=w.dt+dt
  w.area=w.area+c.actualBrake*dt
  if w.dt<.12 then return end
  d.window=nil
  local decel=(w.v-c.v)/w.dt
  local a=-decel+.18+.00038*((w.v+c.v)*.5)^2
  local key=band(c.v)
  if mode=='stopping' then
    a=-a/(w.area/w.dt)
    if a<5 or a>25 or decel<2 or decel>18 then return end
  else
    key=key+100*c.gear
    if a<.5 or a>14 then return end
  end
  cfg[mode]=cfg[mode] or {}
  local r=cfg[mode][key] or {mean=a,count=0}
  r.count=r.count+1
  r.mean=r.mean+clamp(a-r.mean,-2,2)/min(8,r.count)
  if mode=='stopping' then
    r.decel=r.decel or decel
    r.decel=r.decel+(decel-r.decel)/min(8,r.count)
  end
  cfg[mode][key]=r
end

-- Pedal gain is not a tyre limit. Expand the prior in small steps only
-- for speed bands with repeated, stable deceleration and low slip.
function S.braking(cfg,v,pace)
  local _,gain=S.forces(cfg,v)
  local r=cfg.stopping and cfg.stopping[band(v)]
  local ceiling=9.5
  if r and r.count>=3 and r.decel then
    ceiling=ceiling+min(2,.08*r.count,max(0,r.decel-6))
  end
  return min(gain*.88,ceiling)*min(1,pace)
end

-- A failed attempt only affects the approach to the known problem area.
-- No entry in this short-term map is eligible for persistence.
function S.noteIncident(t,s)
  t.practice=t.practice or {}
  local key=math.floor((s%1)*36)
  t.practice[key]=min(1,(t.practice[key] or 0)+.5)
end
function S.cleanLap(t)
  for i,risk in pairs(t.practice or {}) do
    if risk<=.125 then t.practice[i]=nil else t.practice[i]=risk*.5 end
  end
end

function S.plan(t,pace)
  t.pace=pace
  local p,n=t.p,t.n
  local cfg=t.vehicle or {}
  local lat=(cfg.lateral or 6.2)*pace
  for i=0,n-1 do
    local risk=t.caution and t.caution[1+floor(i/n*#t.caution)] or 0
    risk=max(risk,t.practice and t.practice[floor(i/n*36)] or 0)
    p[i].v=min(cfg.top or math.huge,sqrt(lat/max(.0001,abs(p[i].k)))*(1-.08*risk))
    p[i].limit=cfg.top and p[i].v==cfg.top and 'gearing' or 'curve'
    p[i].risk=risk
  end
  for i=2*n-1,0,-1 do
    local a,b=p[i%n],p[(i+1)%n]
    local dec=S.braking(cfg,b.v,pace)
    local used=min(1,abs(a.k)*b.v*b.v/lat)
    local brake=dec*sqrt(max(.12,1-used*used))
    local bound=sqrt(b.v*b.v+2*brake*a.ds)
    if bound<a.v then a.v,a.limit,a.risk=bound,'braking',b.risk end
  end
  local filtered={}
  for i=0,n-1 do
    local sum=0
    for k=-4,4 do sum=sum+(5-abs(k))*p[(i+k)%n].v end
    filtered[i]=min(p[i].v+.20,sum/25)
  end
  for i=0,n-1 do p[i].v=filtered[i] end
end

return S
