-- Sequential requests for a manual gearbox. No simulator dependencies.
local G={}
local Response=require('./response')
local Actions=require('./trial_actions')
local Local=require('./local_policy')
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

-- Compare net speed gain at the same indicated speed. Charge the full
-- observed interruption, and require support in BOTH gears. Do not delay
-- limiter protection when the inferred advantage is uncertain.
function G.advantage(d,c)
  local t=d.t
  local m=t and t.dash and t.dash.model
  if not m or not d.thrust or t.policy~='self' or d.probe or d.shift or d.engaging or d.shiftFault or d.gap or d.mixed
      or d.recovery or d.finishing or d.pit or d.dirty or c.assisted or c.override or c.gas<.95
      or c.brake>.01 or c.spin>.045 or not c.count or c.gear>=c.count or c.v<7 or abs(d.steer or 0)>.06 then return end
  local kmh=math.floor(c.v*3.6+.5)
  if not c.nextKmh or c.nextKmh<=kmh or kmh/c.nextKmh<.54 then return end
  local cfg=t.vehicle
  local gain,noise=Response.contrast(m,kmh,c.gear,c.gear+1,d.steer or 0,cfg.thrust)
  if not gain or gain<=noise then return end
  local interruption=d.shiftCost or .22
  local window=min(1.4,(d.preview or 0)/max(1,c.v))
  if window<=interruption then return end
  return (gain-noise)*(window-interruption)-max(0,d.thrust)*interruption
end

function G.step(d,c,dt)
  d.shiftAdvantage,d.paidShift=nil,nil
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
  if c.override then d.shift,d.engaging=nil,nil return 0,clutch end
  d.coastingNeutral=g==0 and c.v>4 and (d.coastingNeutral or 0)+dt or 0
  if d.coastingNeutral>1.4 then d.shiftAbort,d.shiftFault=true,true end
  if d.shift then
    local s=d.shift
    s.age=s.age+dt
    if g==s.target or (g>0 and g~=s.from) then
      if g==s.target and s.target>s.from then
        d.engaging={gear=g,age=0,matched=0,prior=s.rev,delay=s.age}
      end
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
  -- Gear indication can change before the clutch closes. Require the new
  -- ratio to settle before treating high RPM as a second shift opportunity.
  local e=d.engaging
  if e and e.gear==g and c.limiter and c.limiter>0 and r then
    e.age=e.age+dt
    local expected=c.currentKmh and c.currentKmh>0 and 3.6*c.v/c.currentKmh
    local ratio=r/c.limiter
    local aligned=expected and math.abs(expected-ratio)<.065
      or not expected and e.prior and ratio<e.prior-.045
    e.matched=aligned and e.matched+min(.04,dt) or 0
    if e.matched>=.05 or e.age>.65 then
      -- The indicated gear can lead clutch engagement. Only use a
      -- confirmed ratio and exclude the confirmation dwell itself.
      if e.matched>=.05 and e.delay and d.t and d.t.policy=='self' and not d.t.freeze
          and not d.gap and not d.mixed and not d.pit and not d.finishing and not d.recovery then
        local cost=e.delay+e.age-e.matched
        if cost>.02 and cost<.6 then
          d.shiftCost=d.shiftCost and .75*d.shiftCost+.25*cost or cost
        end
      end
      d.engaging=nil
    end
  else d.engaging=nil end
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
  local learned=Local.gear(d,c)
  if learned and learned.kind=='up' then up=learned.threshold end
  if d.probe and not d.engaging then up=Actions.up(d.probe,d,c,up) end
  local paid=false
  if not learned and not d.probe and r<up*c.limiter and c.count then
    d.shiftAdvantage=G.advantage(d,c)
    paid=d.shiftAdvantage and d.shiftAdvantage>0
  end
  local fall=c.brake>.06 and .73 or .54
  local rotate=d.probe and d.probe.kind=='rotate' and d.probe.gear==g and d.probe
    or learned and learned.kind=='rotate' and learned
  local delayed=d.corner and c.s and d.corner.cells[math.floor(c.s%1*d.corner.length/5)]
  if delayed and delayed.action=='down' then fall=fall-min(.10,delayed.loss) end
  local threshold=fall
  if rotate and c.brake>.06 and abs(d.steer or 0)>.025 and abs(d.beta or 0)<.045 then
    threshold=min(.82,fall+rotate.step)
  end
  if not d.engaging and g<(c.count or 1) and (paid or r>=up*c.limiter) and c.gas>.22 and c.brake<.02
    and c.spin<.12 and c.v>4 then dir=1
  elseif g>1 and r<c.limiter*threshold then
    local lower=c.lowerKmh
    if c.v>8 and ((c.rearLock or 0)>.10 or (c.lockSlip or 0)>.20 or c.spin>.15) then return 0,clutch end
    local safe=lower and lower>0 and c.v*3.6<safeRatio*lower
    if safe or ((not lower or lower<=0) and r<.40*c.limiter and c.v<6) then dir=-1 end
  end
  if dir>0 and paid then d.paidShift=true end
  if dir<0 and (Actions.hold(d.probe,c) or
    learned and learned.kind=='down' and r>=.34*c.limiter and c.v>=6) then dir=0 end
  if dir<0 and rotate and rotate==d.probe and r>=c.limiter*fall then rotate.used=true end
  if dir>0 and d.probe then d.probe.shifted=true end
  if dir~=0 then
    if d.lastTarget~=g+dir then d.missed=0 end
    d.lastTarget=g+dir
    d.shift={age=0,rev=r/c.limiter,from=g,target=g+dir,direct=(d.missed or 0)>=2}
    if dir<0 and c.lowerKmh and c.lowerKmh>0 then d.shift.ratio=c.v*3.6/c.lowerKmh end
    if c.hPattern then clutch=0 end
  end
  return dir,clutch
end
return G
