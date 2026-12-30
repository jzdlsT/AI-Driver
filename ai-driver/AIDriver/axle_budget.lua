-- 0.7.0. Normalised axle capacities, not tyre force measurements.
-- Indicated speed, tachometer, gear and commands only. The engineering
-- controller supplies current lateral utilisation separately, never as a label.
local M={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function clip(v,a,b) return min(b,max(a,v)) end
local function finite(n) return type(n)=='number' and abs(n)<math.huge end
function M.clear(a)
  a.forecast,a.nextFront,a.nextRear,a.nextDrive,a.nextStop,a.futureU=nil,nil,nil,nil,nil,nil
  a.feedGas,a.feedBrake,a.predictedSpeed,a.priorSteer=nil,nil,nil,nil
  a.recentPeak,a.rebound,a.peakAge=nil,nil,nil
  a.requestGas,a.requestBrake,a.audit=nil,nil,nil
  a.first,a.last,a.gear,a.brakeError=nil,nil,nil,nil
  a.transfer,a.conf,a.surge,a.ax,a.drop=0,0,0,0,0
  a.front,a.rear,a.delta,a.soft=nil,nil,nil,nil
  a.request,a.corrected,a.noise,a.sign,a.swing,a.age=nil,false,0,nil,0,0
  a.driveWeight,a.brakeWeight,a.excess,a.overCount=0,0,0,0
end
function M.new() local a={} M.clear(a) return a end

function M.observe(a,t,k,gear,rpm,g,b,stop,drag)
  if not finite(t) or not finite(k) or k<25 or k>600 or not finite(gear) or gear<1
      or not finite(g) or not finite(b) then M.clear(a) return end
  if a.last and (a.gear~=gear or t<a.last or t-a.last>.21) then M.clear(a) end
  local dt=t-(a.last or t)
  if a.last and dt<.045 then return end
  if b<.18 then a.excess,a.overCount=0,0 end
  rpm=finite(rpm) and math.floor(rpm/50+.5)*50 or 0
  k=math.floor(k+.5)
  local p=a.first
  if p and abs(k-a.k)>2+dt*135 then M.clear(a) p=nil end
  if p then
    p.work=p.work+dt*(a.b*stop+drag)
    p.minBrake=min(p.minBrake,a.b)
    p.minGas=min(p.minGas,a.g)
    local age=t-p.t
    if age>=.18 then
      local acc=(k-p.k)/(3.6*age)
      local err=.28/age
      -- Velocity quantisation is particularly important at steady speed.
      local signal=math.max(0,abs(acc)-err*.5)*(acc<0 and -1 or 1)
      a.ax=a.ax+(signal-a.ax)*(1-math.exp(-age/.18))
      a.transfer=clip(-a.ax/9.81,-1.65,1.65)
      a.conf=min(1,a.conf+age*2)
      a.surge,a.drop=a.surge*.32,a.drop*.32
      if p.minGas>.22 and p.rpm>1000 and rpm>1000 then
        local rise=rpm*p.k/(p.rpm*k)-1
        a.surge=max(a.surge,clip((rise-.018-50/p.rpm-1/k)/.09,0,1))
      end
      if p.minBrake>.12 and p.rpm>1200 and rpm>1000 then
        local fall=1-rpm*p.k/(p.rpm*k)
        a.drop=max(a.drop,clip((fall-.018-50/p.rpm-1/k)/.08,0,1))
      end
      a.brakeError=p.minBrake>.18 and b>.18 and (p.work/age+acc) or nil
      -- Confirm sustained over-braking on two disjoint indication
      -- windows. Quantisation and the coast component are already paid.
      if a.brakeError and a.brakeError< -err then
        a.overCount=a.overCount+1
        a.excess=a.overCount>=2 and (-a.brakeError-err) or 0
      else a.excess,a.overCount=0,0 end
      p=nil
    end
  end
  a.first=p or {t=t,k=k,rpm=rpm,work=0,minBrake=b,minGas=g}
  a.last,a.gear,a.k,a.g,a.b=t,gear,k,g,b
end

-- Delta Fz / mg ~ -ax/g * h/L. Unknown CG height, weight distribution
-- and brake bias: symmetric static prior and a confidence-weighted correction.
local function margin(load,turn)
  return sqrt(max(0,(load-turn)*(load+turn)))
end
function M.split(a,cfg,u,drive,braking,ffb)
  if not a or a.conf==0 then return drive,braking end
  local delta=clip(a.transfer*.45/(cfg.wheelbase or 2.65),-.30,.30)
  local f,r=1+2*delta,1-2*delta
  local soft=ffb and ffb.status=='soft' and clip(1-ffb.ratio,0,.5) or 0
  local front=margin(f*(1-soft*.25),u)
  local rear=margin(r,u)
  local mean=(front+rear)*.5
  local driven=cfg.drive=='RWD' and rear or cfg.drive=='FWD' and front or mean
  local neutral=margin(1,u)
  local turn=clip((u-.28)/.65,0,1)
  -- Retain the current combined-load prior at low demand, and retain
  -- the independent lockup, spin and instability protections downstream.
  local weight=a.conf*turn
  -- Transfer redistributes grip but alone does not establish saturation.
  -- Use incremental corrections only on independent evidence of stress.
  a.driveWeight=weight*max(a.surge,soft*2)
  a.brakeWeight=weight*max(a.drop,soft*2)
  local thrust=drive+a.driveWeight*min(0,driven-neutral)*.34-a.surge*a.conf*.27
  local bias=clip(.5+delta*.65,.30,.70)
  local decel=min(front/(2*bias),rear/(2*(1-bias)))
  local stop=braking+a.brakeWeight*min(0,decel-neutral)*.36
  a.front,a.rear,a.delta,a.soft=front,rear,delta,soft
  return clip(thrust,0,1),clip(stop,0,1)
end

-- Predict the response to the current pedal position over a short
-- actuator interval. Same indicated speed / commands as the response model.
-- The measured transfer lags turn-in and throttle pickup by one or more
-- windows. Project only the supported fraction of that change.
function M.preview(a,d,cfg,v,u,dt)
  a.forecast,a.nextFront,a.nextRear,a.nextDrive,a.nextStop,a.futureU=nil,nil,nil,nil,nil,nil
  a.feedGas,a.feedBrake,a.predictedSpeed=nil,nil,nil
  local steer=abs(d.steer or 0)
  local old=a.priorSteer
  a.priorSteer=steer
  if a.conf==0 or not old or dt<=0 or dt>.12 or v<7 or d.locked or d.urgent or d.shift
      or d.mixed or d.dirty or d.wheelShock or d.merging or d.finishing then return end
  local pressure=d.brake>0
  local trust=pressure and d.trustBrake or d.trustGas
  if not trust or trust<=0 then return end
  local uncertainty=pressure and d.brakeSD or d.driveSD
  local base=pressure and d.stopping or d.thrust
  local support=a.conf*trust/(1+(uncertainty or 0)/max(1,base))
  local drag=.18+.00038*v*v
  local coast=d.overrun or drag
  local accel=d.gas*(d.thrust-drag)-(1-d.gas)*coast-d.brake*d.stopping
  local horizon=.18
  local ax=a.ax+support*(accel-a.ax)
  local speed=max(0,v+horizon*(a.ax+ax)*.5)
  -- At constant wheel angle lateral demand scales with velocity squared.
  -- Limit steering extrapolation to the evidence from the last interval.
  local trend=clip((steer-old)*horizon/dt/max(.03,steer),-.25,.25)
  local lateral=u*(speed/v)^2*(1+trend*support)
  local delta=clip(-ax/9.81*.45/(cfg.wheelbase or 2.65),-.30,.30)
  local front=margin((1+2*delta)*(1-(a.soft or 0)*.25),lateral)
  local rear=margin(1-2*delta,lateral)
  local bias=clip(.5+delta*.65,.30,.70)
  a.nextFront,a.nextRear,a.futureU=front,rear,lateral
  a.nextDrive=cfg.drive=='FWD' and front or cfg.drive=='RWD' and rear or (front+rear)*.5
  a.nextStop=min(front/(2*bias),rear/(2*(1-bias)))
  a.forecast,a.predictedSpeed=support,speed
end

-- Apply only to a rising partial throttle while lateral demand increases.
-- If grip is recovering, release the damping. No throttle floor or delayed lift.
function M.pickup(a,request,now,u,dt)
  -- Require a real dip in applied throttle first. Isolated normal exits
  -- and the first opening should not pay for hypothetical oscillations.
  local peak=a.recentPeak or now
  a.peakAge=(a.peakAge or 0)+dt
  a.rebound=max(0,(a.rebound or 0)-dt)
  if peak-now>.08 and a.peakAge<=.28 then
    a.rebound=.24
    peak=now
  end
  if now>=peak or a.peakAge>.28 then a.recentPeak,a.peakAge=now,0 end
  if not a.forecast or request<=now or request>=.995 or a.futureU<=u or a.rebound<=0 then return request end
  local pressure=clip(a.futureU-a.nextDrive,0,1)
  local risk=pressure*clip((a.futureU-u)/.18,0,1)*a.forecast
  local adjusted=request-(request-now)*risk*.55
  a.feedGas=request-adjusted
  return adjusted
end
-- Trail off only if indicated deceleration already exceeds the remaining
-- demand beyond speed quantisation. Avoid double-counting prior relief.
function M.trail(a,force,need,measured,u,stopping)
  if not a.forecast or not measured or a.futureU<=u or u<=.2 or force<=0 then return force end
  local surplus=measured-need-.28/.30
  local pressure=force-a.nextStop*stopping
  if surplus<=0 or pressure<=0 then return force end
  local trim=min(pressure,surplus)*a.forecast*clip((a.futureU-u)/.18,0,1)
  a.feedBrake=trim/stopping
  return force-trim
end

-- Trim only when measured deceleration exceeds the remaining demand
-- and turn-in has begun. A deficit or an urgent command wins immediately.
function M.release(a,force,need,measured,u)
  if not a or a.excess<=0 or not measured or measured<=need or u<.2 then return force end
  local surplus=min(a.excess,measured-need)
  return force-min(force*.15,surplus*.5*min(1,u*2))
end

-- Suppress only short repeated reopenings in a loaded corner. Never delay
-- releasing the throttle, initial throttle application, full power or a stop.
function M.pedal(a,g,now,dt,loaded)
  if not a then return g end
  if not loaded or g<=0 or g>=.995 or dt>.12 or dt<=0 then
    a.age=0
    a.sign,a.swing,a.noise,a.request=nil,0,0,nil
    return g
  end
  local diff=now-(a.request or now)
  a.request=now
  a.noise=(a.noise or 0)*math.exp(-dt/.15)
  a.age=(a.age or 0)+dt
  if abs(diff)>.0001 then
    local sign=diff>0 and 1 or -1
    if a.sign~=sign then
      if a.age<.14 and (a.swing or 0)>.028 then a.noise=min(1,a.noise+.55) end
      a.swing,a.sign,a.age=0,sign,0
    end
    a.swing=(a.swing or 0)+abs(diff)
  end
  if g>now and a.noise>.68 then
    return now+(g-now)*(1-.48*a.noise*min(1,(1-g)*4))
  end
  return g
end
-- Diagnostic only. Count a one-step counterfactual only when the final
-- actuator path agrees with the audited request. Never feed it back.
function M.account(t,a,g,b)
  local z=a.audit
  a.audit=nil
  if not z or not z.out or abs(z.out-g)>.00001 or abs(z.stop-b)>.00001 then return end
  local dt=z.dt
  t.audited=t.audited+dt
  if z.front then t.frontTime=t.frontTime+dt end
  if z.rear then t.rearTime=t.rearTime+dt end
  if z.soft then t.softTime=t.softTime+dt end
  local dg,db=z.gas-g,z.brake-b
  if dg>.001 then
    t.gTime,t.gArea=t.gTime+dt,t.gArea+dt*dg
    if z.reopen then t.reopenTime=t.reopenTime+dt end
  end
  if db>.001 then t.bTime,t.bArea=t.bTime+dt,t.bArea+dt*db end
end
return M
