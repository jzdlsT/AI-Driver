-- Sequential requests for a manual gearbox. No simulator dependencies.
local G={}
local Actions=require('./trial_actions')
-- Learn from observed response, never assume an earlier request is better.
-- Downshift transient RPM (including blip) can exceed the steady-state ratio.
local min,max,abs=math.min,math.max,math.abs
local function feedback(d,c,dt)
  local box=d.t and d.t.vehicle and d.t.vehicle.box
  if not box or d.t.freeze or d.study or c.override or d.recovery or d.finishing or d.mixed
    or not c.rpm or not c.limiter or c.limiter<1000 or dt>.09 or c.v<6 then
    d.afterDown,d.powerRun=nil,nil
    return
  end
  local s=d.shift
  if s and s.target<s.from and c.gear==s.target and s.ratio then
    d.afterDown={key=s.from,age=0,peak=0,ratio=s.ratio}
  end
  local a=d.afterDown
  if a then
    a.age=a.age+dt
    a.peak=max(a.peak,c.rpm/c.limiter)
    if (c.rearLock or 0)>.13 then a.slid=true end
    if a.age>=.22 then
      local r=box.down[a.key] or {n=0,extra=0}
      r.n=r.n+1
      r.extra=max(.92*r.extra,min(.18,max(0,a.peak-a.ratio)))
      if a.slid then r.extra=max(r.extra,.135) end
      box.down[a.key]=r
      d.downResult={from=a.key,peak=a.peak,extra=r.extra,slid=a.slid}
      d.afterDown=nil
    end
  end
  if s or (d.cooldown or 0)>0 or c.gas<.98 or (c.actualGas or 0)<.96 or c.brake>.01
    or c.spin>.08 or (c.lat or 0)>2 or c.gear<1 or c.assisted then
    d.powerRun=nil return
  end
  local w=d.powerRun
  if not w or w.g~=c.gear then d.powerRun={g=c.gear,v=c.v,age=0} return end
  w.age=w.age+dt
  if w.age<.14 then return end
  local accel=(c.v-w.v)/w.age
  d.powerRun=nil
  if accel<.2 or accel>14 then return end
  -- Only compare adjacent gears with actual overlap in the same speed bin.
  local key=math.floor((c.v+w.v)/4)
  local r=box.power[c.gear*100+key] or {n=0,a=accel}
  r.n=min(12,r.n+1)
  r.a=r.a+(accel-r.a)/r.n
  box.power[c.gear*100+key]=r
end

function G.step(d,c,dt)
  local g,r=c.gear,c.rpm
  local clutch=1
  if not c.auto then feedback(d,c,dt) end
  if c.auto then d.shift=nil return 0,clutch end
  if not c.autoClutch and c.v<5 then
    if g==0 or c.brake>.1 then clutch=0
    elseif c.adaptiveLaunch and r and g==1 then
      -- Reduce engagement if engine speed collapses under load. Smoothly
      -- feed the clutch back in with road speed rather than riding a stall.
      local catch=min(1,max(0,(r-550)/1500))
      local roll=min(1,c.v/5)
      local aim=roll+(1-roll)*catch
      clutch=min(aim,(d.engaged or 0)+dt*2)
    else clutch=math.min(1,.23+c.v*.16+math.min(.22,(r or 0)/14000)) end
  end
  d.engaged=clutch
  if c.override then d.shift=nil return 0,clutch end
  d.coastingNeutral=g==0 and c.v>4 and (d.coastingNeutral or 0)+dt or 0
  if d.coastingNeutral>1.4 then d.shiftAbort,d.shiftFault=true,true end
  if d.shift then
    local s=d.shift
    s.age=s.age+dt
    if g==s.target or (g>0 and g~=s.from) then
      d.shift,d.cooldown,d.missed,d.blocked=nil,.20,0,nil
      return 0,clutch
    end
    if s.age<.52 or g==0 and s.age<1 then
      return 0,c.hPattern and 0 or clutch
    end
    -- A delayed or refused request must never queue another gear blindly.
    d.shift=nil
    d.missed=(d.missed or 0)+1
    d.cooldown=.3
    d.refused={from=s.from,target=s.target,actual=g,count=d.missed}
    if d.missed>=3 then
      d.blocked,d.cooldown,d.shiftFault=g,1.2,true
      if d.missed>=6 then d.shiftAbort=true end
    end
  end
  d.cooldown=math.max(0,(d.cooldown or 0)-dt)
  if d.blocked and d.blocked~=g then d.blocked,d.missed=nil,0 end
  if d.cooldown<=0 then d.blocked=nil end
  if d.shiftAbort or d.blocked or d.cooldown>0 or g<1 or not r or not c.limiter or c.limiter<1000 then
    return 0,clutch
  end
  local dir=0
  local box=d.t and d.t.vehicle and d.t.vehicle.box
  local down=box and box.down[g]
  local safeRatio=down and min(.88,.96-down.extra) or .88
  local up=.956
  if box and r>=.92*c.limiter then
    local key=g*100+math.floor(c.v/2)
    local now,nextGear=box.power[key],box.power[key+100]
    if now and nextGear and min(now.n,nextGear.n)>=3 and nextGear.a>now.a*1.10+.15 then up=.92 end
  end
  if d.probe then up=Actions.up(d.probe,d,c,up) end
  if g<(c.count or 1) and r>=up*c.limiter and c.gas>.22 and c.brake<.02
    and c.spin<.12 and c.v>4 then dir=1
  elseif g>1 and r<c.limiter*(c.brake>.06 and .73 or .54) then
    local lower=c.lowerKmh
    if c.v>8 and ((c.rearLock or 0)>.10 or (c.lockSlip or 0)>.20 or c.spin>.15) then return 0,clutch end
    local safe=lower and lower>0 and c.v*3.6<safeRatio*lower
    if safe or ((not lower or lower<=0) and r<.40*c.limiter and c.v<6) then dir=-1 end
  end
  if dir<0 and Actions.hold(d.probe,c) then dir=0 end
  if dir>0 and d.probe then d.probe.shifted=true end
  if dir~=0 then
    if d.lastTarget~=g+dir then d.missed=0 end
    d.lastTarget=g+dir
    d.shift={age=0,from=g,target=g+dir,direct=(d.missed or 0)>=2}
    if dir<0 and c.lowerKmh and c.lowerKmh>0 then d.shift.ratio=c.v*3.6/c.lowerKmh end
    if c.hPattern then clutch=0 end
  end
  return dir,clutch
end
return G
