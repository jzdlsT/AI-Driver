-- Distance-domain longitudinal control. SI units. No AC, UI, or speed-plan lookup.
local M={}
local Search=require('./pedal_search')
local Actions=require('./trial_actions')
local Exit=require('./exit_response')
local Axle=require('./axle_response')
local Budget=require('./axle_budget')
local Capability=require('./capability')
local Corner=require('./corner_response')
local Practice=require('./practice')
local Lift=require('./lift_test')
local Line=require('./line_search')
local Approach=require('./approach')
local Local=require('./local_policy')
local T=require('./transfer')
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
local function clamp(x,a,b) return min(b,max(a,x)) end

-- Effective zero-throttle engine drag prior. Do not assume clutch engagement
-- through gear changes. Air and rolling losses apply even in neutral.
function M.engine(c)
  if not c.gear or c.gear<1 or c.disconnected or not c.rpm or not c.limiter
    or c.limiter<=1100 or c.v<4 then return 0 end
  local rev=clamp((c.rpm-1100)/(c.limiter-1100),0,1)
  return min(1.25,2.1*rev/(c.gear+.6))
end

-- Suppress single-sample kinks, retaining sustained curvature in both directions.
function M.prepare(t)
  local p,n=t.p,t.n
  for i=0,n-1 do
    local a=p[i]
    local sum,len=0,0
    for j=-3,3 do
      local b=p[(i+j)%n]
      sum=sum+(4-abs(j))*b.k
      len=len+b.ds
    end
    local wide=0
    for j=-8,8 do wide=wide+(9-abs(j))*p[(i+j)%n].k end
    a.turn=.33*abs(sum/16)+.67*abs(wide/81)
    local first,last=p[(i-3)%n],p[(i+4)%n]
    a.slope=first.y and last.y and clamp((last.y-first.y)/len,-.14,.14) or 0
  end
  if t.bank then
    for i=0,n-1 do p[i].shape=T.shape(t,i) end
  end
end

-- Build the feasible set from the current surface and force budget. E=v^2.
-- Keep lateral and longitudinal demands inside the same friction ellipse.
-- Engineering steering/geometry still uses the simulator. Lateral grip
-- is a model prior, not a label inferred from the controller's own commands.
-- In a bend of curvature k: v^2 k <= a0 + aero v^2. Solve at the
-- bend's prospective speed rather than carrying straight-line downforce in.
local function bounds(d,c,i,u,ay,ax,base,aero)
  local t=d.t
  local p,n=t.p,t.n
  local horizon=clamp(c.v*c.v/(1.30*ax)+c.v*.65+35,70,550)
  local nodes=d.nodes or {}
  d.nodes=nodes
  local s,k=-u*p[i].ds,0
  repeat
    k=k+1
    local a=p[i]
    local q=nodes[k] or {}
    nodes[k]=q
    q.s,q.ds,q.grade=s,a.ds,9.81*a.slope
    q.reference,q.confirmed,q.proposal=nil,nil,nil
    -- Transfer stores achieved loads relative to the .92 prior.
    -- Do not multiply the same gain into an already faster trial.
    if base then
      local turn=a.turn
      if d.routeModel then
        local y,k=Line.shape(d.routeModel,(c.s*t.length+s)%t.length,false,c.s*t.length+s>=t.length)
        -- First order offset-curve curvature, signed in corridor coordinates.
        if y~=0 then turn=abs((a.k<0 and -turn or turn)/(1-a.k*y)+k) end
      end
      q.cap=base/max(.0001,turn-aero)
      if t.vehicle.envelope and turn>.0005 then
        local lateral=Capability.get(t.vehicle.envelope,sqrt(q.cap))
        q.cap=q.cap*lateral/(t.vehicle.lateral*1.17)
      end
      if d.corner and turn>.0005 then
        local gain,probeStep=Corner.factor(d.corner,c.s*t.length+s,sqrt(q.cap),d.probe)
        if probeStep and q.cap*gain<c.v*c.v*1.5 then
          d.probe.used=true
          d.probe.applied=min(d.probe.applied or probeStep,probeStep)
        end
        if d.practice then
          local at=c.s*t.length+s
          local confirmed=Practice.factor(d.practice,at,true)
          local proposal=Practice.factor(d.practice,at)
          if d.trials and d.trials.restore then
            confirmed=1+(confirmed-1)*d.trials.restore
            proposal=confirmed
          end
          if gain<1 or d.readOnly then proposal=confirmed end
          q.confirmed,q.proposal=confirmed,proposal
          q.reference=q.cap*gain*confirmed
          gain=gain*proposal
        end
        q.cap=q.cap*gain
      end
    else
      local pace=t.pace or d.pace
      local gain=not d.mixed and a.learned and pace>=.92 and max(1,.92*a.learned/pace) or 1
      q.cap=ay*gain*(1-.14*(a.risk or 0))/max(.0001,a.turn)
    end
    s,i=s+a.ds,(i+1)%n
  until s>horizon or k==n
  local energy,at,cap=math.huge,0,0
  local shadow,origin=math.huge,0
  for j=k,1,-1 do
    local q=nodes[j]
    local lat=min(1,energy/q.cap)
    local dec=max(1,ax*sqrt(max(.035,1-lat*lat))+q.grade+.16+.00032*min(energy,c.v*c.v))
    energy=energy+2*q.ds*dec
    if q.cap<=energy then energy,at,cap=q.cap,q.s,q.cap end
    q.bound,q.at,q.corner=energy,at,cap
    local binding=at==q.s and q or nodes[j+1]
    if binding==q then q.activeGain,q.activeTrial=q.confirmed,q.proposal
    else q.activeGain,q.activeTrial=binding.activeGain,binding.activeTrial end
    if d.practice and d.practice.searching then
      local limit=q.reference or q.cap
      local use=min(1,shadow/limit)
      local slow=max(1,ax*sqrt(max(.035,1-use*use))+q.grade+.16+.00032*min(shadow,c.v*c.v))
      shadow=shadow+2*q.ds*slow
      if limit<=shadow then shadow,origin=limit,q.s end
      q.shadow,q.origin=shadow,origin
    end
  end
  return nodes,k
end

local function sample(nodes,k,s)
  local l,h=1,k
  while h-l>1 do
    local m=math.floor((l+h)/2)
    if nodes[m].s<=s then l=m else h=m end
  end
  local a,b=nodes[l],nodes[h]
  return a.bound+(b.bound-a.bound)*clamp((s-a.s)/a.ds,0,1),a
end

-- A: can we keep accelerating through the actuator delay and still enter?
-- Account for pressure already built. Lift when coasting is sufficient.
local function entry(d,c,n,k,power,brake,loss,engine,dt)
  local v=c.v
  local delay=.21+.22*d.gas+.14*max(0,1-d.brake*1.5)
  delay=Actions.preview(d.probe,delay)
  local travel=v*delay+1.5
  local residual=(power*d.gas*.5-d.stopping*d.brake-loss-engine*(1-d.gas))*delay
  local future=max(0,v+residual)
  local allowed,q=sample(n,k,travel)
  local spare=(allowed-future^2)/(2*max(4,v*.19))
  if d.practice and d.practice.searching and q.bound-q.shadow>.1
      and q.shadow-future^2<2*max(4,v*.19)*power then
    Practice.touch(d.practice,c.s*d.t.length+q.origin)
  end
  -- Once committed, distribute the remaining braking work over the actual
  -- distance to the active constraint. Do not release at the first positive margin.
  local total=(v*v-q.corner)/(2*max(3,q.at))
  d.entryDecel=max(0,total)
  local extra=(future^2-allowed)/(2*max(5,v*.32))
  local need=max(total-loss-engine,0)
  local strong=need>1.6 and q.at>travel+3
  if spare<.65 and strong then d.committed=true end
  if not strong or spare>12 and need<.55*brake then d.committed=false end
  local correction052=0
  if d.t.policy=='self' then correction052=Approach.feedback(d,c,dt,q,strong,need,spare) end
  -- At the apex use the remaining lateral grip. A small overshoot of the
  -- nominal curvature constraint alone is not evidence for another brake tap.
  local supported=d.lat>5*c.grip and d.slip<1.02 and abs(d.error)<.85
    and abs(d.beta or 0)<.04 and future^2<allowed*1.13
  if d.committed or extra>(supported and 3.4 or 1.4) then
    -- Pressure changes also change the lookahead. Avoid feeding that
    -- change back as an immediate lift while substantial work remains.
    local correction=max(-.32*need,extra)
    local force=clamp(need+.55*correction,0,brake)
    if d.responseError and strong and d.committed and not d.locked then
      force=clamp(force+d.responseError*min(1,need/3),0,brake)
    end
    if not strong then force=min(brake,extra) end
    -- Both estimates can describe the same deficiency. Do not add them.
    -- Top up a premature release, not an already adequate request.
    -- Decide from this frame's proposal to avoid alternating every tick.
    local topup=min(correction052,max(0,need-force))
    if d.urgent then d.urgent=topup>0 end
    force=min(brake,force+topup)
    if d.axles and d.committed and strong and not d.urgent and not d.locked and not c.assisted
        and not c.disconnected and spare>0 and not d.probe and (d.decelGap or 0)==0 then
      local released=Budget.release(d.axles,force,total,d.measured,d.utilization)
      if released==force and d.brake>0 and not d.shift and not d.wheelShock then
        released=Budget.trail(d.axles,force,total,d.measured,d.utilization,d.stopping)
      end
      if released<force and d.tyres then d.tyres.trimmed=d.tyres.trimmed+1 end
      if released<force and released>1 then d.trimFrom=force/d.stopping end
      force=released
    end
    if d.t.policy=='self' then d.force052=force end
    if force>1 then return 0,force/d.stopping,spare,q end
  end
  if d.t.policy=='self' then
    -- Net a = g*(thrust+engine) - rolling/grade - engine. Use actual
    -- thrust here: combined grip limits the command separately below.
    -- A committed deceleration remains a lift even below brake onset.
    return Approach.drive(spare,loss,engine,d.thrust,strong or d.committed),0,spare,q
  end
  if spare<.65 then return 0,0,spare,q end
  return clamp((spare+loss)/power,0,1),0,spare,q
end

-- B: simulate alternative first actions, then a common braking/traction
-- continuation over equal path distance. Penalise predicted infeasibility.
local function rollout(d,c,n,k,power,brake,loss,engine)
  -- Optimise directly in pedal units. The same availability and rate
  -- limits apply to the simulated pedal as to the actuator.
  local lo,hi=-brake/d.stopping,power/d.thrust
  local best,action,margin=math.huge,0,0
  local goal=max(7,c.v*.95)
  local previous=clamp(d.gas-d.brake,lo,hi)
  local function cost(a)
    local g,b,v,s,time,penalty=d.gas,d.brake,c.v,0,0,0
    local reserve
    for j=1,16 do
      local dt=.09
      local cmd=a
      if j>3 then
        local bound=sample(n,k,s+v*.28+1.5)
        -- Normalised continuation demand. Keep losses in the plant only.
        cmd=clamp((bound-v*v)/max(2,v*3),lo,hi)
      end
      if cmd<0 then
        g=max(0,g-5*dt)
        b=b+clamp((g>0 and 0 or -cmd)-b,-3.6*dt,3.2*dt)
      else
        b=max(0,b-3.6*dt)
        g=g+clamp((b>0 and 0 or cmd)-g,-3.6*dt,1.9*dt)
      end
      local acc=min(g*d.thrust,power)-min(b*d.stopping,brake)-loss-(1-g)*engine
      local ds=min(goal-s,max(.1,v+.5*acc*dt)*dt)
      local nextV=sqrt(max(.01,v*v+2*acc*ds))
      time=time+2*ds/max(.1,v+nextV)
      s,v=s+ds,nextV
      local e=sample(n,k,s+1.5)
      local gap=(e-v*v)/(2*max(3,v*.2))
      reserve=min(reserve or gap,gap)
      penalty=penalty+.012*max(0,-gap)^2
      if s>=goal then break end
    end
    local score=time+(goal-s)/max(1,v)+penalty+.002*(a-previous)^2
    if score<best then best,action,margin=score,a,reserve end
    return score
  end
  -- Bracket on both sides of zero, then refine continuously around
  -- the best sample. Keep the endpoints for full throttle and hard braking.
  cost(lo) cost(0) cost(hi) cost(previous)
  cost(lo*.5) cost(hi*.5)
  local delta=max(-lo,hi)*.25
  for iter=1,3 do
    local x=action
    local l,r=max(lo,x-delta),min(hi,x+delta)
    local mid=best
    local left,right=cost(l),cost(r)
    if x>l and x<r and left>=mid and right>=mid then
      local a,b=(left-mid)/(x-l),(right-mid)/(r-x)
      if a+b>1e-10 then cost(x+.5*((r-x)*a-(x-l)*b)/(a+b)) end
    end
    delta=delta*.5
  end
  local _,q=sample(n,k,c.v*.25)
  return max(0,action),max(0,-action),margin,q
end

function M.refresh(t)
  if not t.p[0].turn or not t.shaped then
    M.prepare(t)
    t.shaped=true
  end
  local matches=0
  for i=0,t.n-1 do
    local p=t.p[i]
    p.learned=T.factor(t.bank,p.shape,t.vehicle.lateral*1.17*.92)
    if p.learned>1 then matches=matches+1 end
  end
  return matches
end

-- Within a single brake application compare the change of indicated speed
-- with the work already requested. No fitted state or cross-lap updates.
local function follow(d,c,dt)
  if d.brake<.18 or d.locked or dt>.12 or c.v<7 or c.assisted or c.override then
    d.pressureWindow,d.responseError=nil,nil
    return
  end
  local v=math.floor(c.v*3.6+.5)/3.6
  local w=d.pressureWindow
  if not w then
    d.pressureWindow={v=v,t=0,work=0}
    return
  end
  w.t=w.t+dt
  w.work=w.work+dt*(d.brake*d.stopping+d.overrun)
  if w.t>=.35 then
    local err=(w.work-(w.v-v))/w.t
    local noise=.28/w.t
    local observed=max(0,err-noise*.5)
    d.responseError=min(.28*d.stopping,(d.responseError or 0)*.42+observed*.68)
    w.v,w.t,w.work=v,0,0
  end
end
function M.step(d,c,dt,i,u)
  d.trimFrom=nil
  if d.axles then d.axles.audit=nil end
  local t=d.t
  if not t.p[i].turn then M.prepare(t) end
  local factor=clamp(c.grip,.35,1)*(d.condition or 1)^2
  local base,aero,ay,ax,stopFactor
  if t.policy=='self' then
    local tests=d.trials or d.recalled
    d.practice=tests and (tests.ready or tests.restore) and not tests.disabled and not tests.paused
      and not d.dirty and not d.changed and (not d.mixed or d.verifiedClock) and not d.recovery
      and not d.finishing and not d.stopAfter and not c.pit and not c.override and c.out<4
      and (not d.merging and c.out==0 or not c.unstable and abs(d.beta or 0)<.04
        and (d.slip or 0)<1.03 and (d.diverging or 0)<.65 and not d.gap) and tests.practice or nil
    if d.recalled and (d.gap or d.shiftFault or d.locked or c.disconnected or c.unstable or not d.corner) then d.practice=nil end
    if tests and tests.restore and d.merging and not d.replanned then d.practice=nil end
    d.readOnly=d.merging or c.out>0 or tests and tests.restore
    follow(d,c,dt)
    if d.axles then
      local a=d.axles
      if d.gap or d.recovery or c.disconnected or c.override or c.pit or d.merging or c.out>0
          or dt>.20 or d.shift or d.shiftFault or d.resumeTime then Budget.clear(a)
      else
        Budget.observe(a,c.clock and c.clock*.001 or d.time,c.v*3.6,c.gear,c.rpm,
          d.gas,d.brake,d.stopping,d.overrun or 0)
        if a.brakeError and d.tyres and not d.locked and not c.assisted then
          local s=d.tyres
          s.brakeN,s.error=s.brakeN+1,s.error+abs(a.brakeError)
        end
        a.brakeError=nil
      end
    end
    base=(t.vehicle.lateral or 6.2)*1.17*factor
    aero=(t.vehicle.aeroPrior or 0)*factor
    ay=base+aero*c.v*c.v
    if t.vehicle.envelope then ay=Capability.get(t.vehicle.envelope,c.v)*factor end
    d.referenceAy=nil
    if d.corner then
      -- A conservative approach does not remove actual braking capacity.
      local gain=Corner.factor(d.corner,c.s*t.length,c.v,d.probe)
      if d.practice then
        local confirmed=Practice.factor(d.practice,c.s*t.length,true)
        if tests.restore then confirmed=1+(confirmed-1)*tests.restore end
        d.referenceAy=ay*max(1,gain)*confirmed
        gain=max(1,gain)*(gain>=1 and not d.readOnly and Practice.factor(d.practice,c.s*t.length) or confirmed)
      end
      ay=ay*max(1,gain)
    end
    -- Allow uncertainty in measured stopping gain. As evidence grows
    -- the prior yields to observations, including below-prior performance.
    -- The indicated deceleration already includes surface grip. Correct
    -- only the unobserved part. Keep transient, off-road and cold derating.
    local surface=clamp(c.grip,.35,1)
    local support=(d.changed or c.out~=0) and 0 or d.trustBrake
    stopFactor=(surface+(1-surface)*support)*(d.condition or 1)^2
    -- Unobserved brake gain is especially uncertain in a new car. Reserve
    -- distance before turn-in, not a permanent pedal cap.
    ax=max(1,d.stopping*Capability.reserve(t.vehicle.envelope,c.v,support)-d.trustBrake*d.brakeSD)*stopFactor
  else
    ay=(t.vehicle.lateral or 6.2)*1.17*(t.pace or d.pace)*factor
    ax=min(8.35,d.stopping*.76)*factor
  end
  local lat=abs(c.lat or 0)
  d.lat=(d.lat or lat)+(lat-(d.lat or lat))*(1-math.exp(-dt/.10))
  -- Continuous combined-load prior. The old hard 30% floor pinned the
  -- pedal through high-load corners. Retreat faster on driven-wheel slip.
  local utilization=d.lat/(base and ay or max(ay,8.35*factor))
  local room=1-utilization^2
  local share=min(1,sqrt(.5*(room+sqrt(room*room+.024))))
  local driveShare=min(1,share+.14*math.exp(-3*max(0,utilization-1))
    *clamp(1-(c.spin or 0)/.09,0,1))
  local uncutPower=min(d.thrust,ax*driveShare)
  if base and d.axles then
    local cue=t.dash.ffb and t.dash.ffb.estimate
    if not cue or d.wheelShock or abs(cue.kmh-c.v*3.6)>5 or abs(d.steer-cue.steer)>.015
        or not cue.time or not t.dash.last or t.dash.last-cue.time>.15 then cue=nil end
    local x,y=Budget.split(d.axles,t.vehicle,utilization,driveShare,share,cue)
    if not c.pit and not c.disconnected and not c.override and not c.assisted and not d.recovery
        and not d.gap and c.out==0 and not d.probe then
      Budget.preview(d.axles,d,t.vehicle,math.floor(c.v*3.6+.5)/3.6,utilization,dt)
    else d.axles.forecast,d.axles.priorSteer=nil,nil end
    if d.tyres and (x~=driveShare or y~=share) then d.tyres.adjusted=d.tyres.adjusted+1 end
    driveShare,share=x,y
  end
  local brake=max(.5,(base and d.stopping*.90*stopFactor or min(8.9*factor,d.stopping*.90))*share)
  -- Keep longitudinal headroom before a rapid steering reversal.
  local ahead=t.p[(i+math.floor(c.v*.32/t.step))%t.n]
  local predicted=min(d.lat+.9,max(0,c.v*c.v*ahead.turn))
  if predicted>ay*.5 and c.v>8 then
    brake=min(brake,ax*sqrt(max(.09,1-min(1,predicted/(ay*1.28))^2)))
  end
  local power=min(d.thrust,ax*driveShare)
  local engine=M.engine(c)
  local drag=.18+.00038*c.v*c.v
  if base then
    if not c.disconnected and c.gear and c.gear>0 then engine=max(0,d.overrun-drag) end
  else
    T.observe(d,c,t.p[i],dt)
    engine=T.engine(not d.mixed and t.bank or nil,c,engine)
  end
  local loss=drag+9.81*t.p[i].slope
  d.previewScale=d.corner and Corner.brakeScale(d.corner,c.s*t.length) or 1
  local n,k=bounds(d,c,i,u,ay,ax*d.previewScale,base,aero)
  local fn=t.policy=='rollout' and rollout or entry
  d.force052,d.urgent,d.need052,d.entryDecel=0,false,0,nil
  d.available052,d.ax052,d.utilization=brake,ax,utilization
  local g,b,reserve,q=fn(d,c,n,k,power,brake,loss,engine,dt)
  d.refGas063,d.refBrake063=g,b
  d.constraintGain,d.constraintTrial=q.activeGain or 1,q.activeTrial or 1
  g,b=Search.apply(not d.readOnly and d.practice,d,c,g,b,reserve,brake)
  g,b=Lift.apply(not d.readOnly and d.practice,d,c,g,b,reserve)
  d.rawGas,d.rawBrake,d.horizonTurn=g,b,ahead.turn
  -- Check opportunity on the unmodified proposal. This shadow request
  -- cannot mutate a live experiment, actuators, or any driver state.
  d.gasRoom=nil
  if d.trials and d.trials.ready and not d.trials.disabled then
    d.gasRoom=0
    if b==0 and g<.99 and c.gear>0 and power/d.thrust>g then
      local shadow={kind='gas',gear=c.gear,speed=max(1,c.v),x=0,step=1}
      local raised=Actions.pedals(shadow,d,c,g,b,reserve,brake)
      d.gasRoom=max(0,min(raised,power/d.thrust)-g)
    end
  end
  local action=d.probe or (base and Local.gas(d,c))
  d.gasTest=nil
  d.pedalTrial=false
  d.baseGas,d.exitRoom=nil,nil
  d.carryRoom=base and b>0 and Axle.room(d,c,b,reserve) or 0
  if base and d.trials then
    local prior=power/d.thrust
    local offered=Exit.apply(d,c,g,prior,reserve,action)
    if offered>prior then power=offered*d.thrust end
  end
  if action and action.kind~='exit' then
    local original,originalBrake,used=g,b,action.used
    g,b=Actions.pedals(action,d,c,g,b,reserve,brake)
    d.pedalTrial=action==d.probe and (g~=original or b~=originalBrake or
      (action.kind=='point' or action.kind=='joint') and action.used==true)
    if action.kind=='gas' and g==original and not action.used then
      action.denied=action.denied or (b>0 and 'braking' or c.assisted and 'assist' or 'no-margin')
    end
    if g>original then
      -- A lift test changes only the preview proposal, never grip limits.
      if min(g,power/d.thrust)>original+.0001 then
        d.gasTest=d.probe and 'trial' or 'reuse'
      else action.used=used action.denied='combined' end
    end
  end
  d.filter='none'
  -- Merge adjacent braking requests. An isolated weak demand first gets
  -- a short lift. A late entry, strong demand or pit restriction bypasses it.
  d.weak=b>0 and (d.weak or 0)+dt or 0
  local brief=d.lat>ay*.70 and d.slip<1.05 and abs(d.error)<1 and b<.28
  if b>0 and b<.36 and d.brake<.04 and d.weak<(brief and .23 or .12) and reserve>(brief and -5 or -3) then b=0 d.filter='weak' end
  if g==0 and d.gas==0 and reserve<0 and b<.32 and d.lat>ay*.65 then
    b=d.brake+(b-d.brake)*(1-math.exp(-dt/.085))
    if b<.005 then b=0 end
  end
  if b>0 and d.brake<.03 and abs(d.beta or 0)>.042 and d.lat>ay*.75 and reserve> -4 then b=0 end
  if b>0 then d.release=.16 else d.release=max(0,(d.release or 0)-dt) end
  if d.release>0 and reserve<2 then g=0 d.filter='release' end
  if d.referenceAy and ay>d.referenceAy and d.practice.searching and g>0 then
    local u0=d.lat/d.referenceAy
    local r0=1-u0*u0
    local prior=sqrt(.5*(r0+sqrt(r0*r0+.024)))+.14*math.exp(-3*max(0,u0-1))*clamp(1-(c.spin or 0)/.09,0,1)
    if min(g,power/d.thrust)>ax*prior/d.thrust+.002 then Practice.touch(d.practice,c.s*t.length) end
  end
  local uncapped=g
  if g>power/d.thrust then d.filter='combined' end
  g=min(g,power/d.thrust)
  if d.axles then
    local a=d.axles
    local ordinary=b==0 and d.brake==0 and utilization>.38 and not d.urgent and not d.locked
      and not d.shift and not d.merging and not d.wheelShock and not d.pedalTrial
      and not c.override and not c.pit and not c.disconnected and (c.spin or 0)<.07
      and d.slip<1.04 and abs(d.beta or 0)<.04 and a.conf>0
    local request=g
    if ordinary and d.filter=='combined' and not d.probe and not d.gasTest then
      g=Budget.pickup(a,g,d.gas,utilization,dt)
    else a.recentPeak,a.rebound,a.peakAge=nil,nil,nil end
    g=Budget.pedal(a,g,d.gas,dt,ordinary)
    a.requestGas,a.requestBrake,a.corrected=request,b,g<request
    if a.corrected then d.filter='reopen' end
  end
  -- Filter ordinary requests in seconds, before the independent emergency,
  -- spin, lock, pit and end-of-stint guards. Never overlap the two pedals.
  -- Hold the plan fixed and remove the final drive cap correction,
  -- re-opening damping and explicit brake release for one command only.
  local audit
  if d.axles and d.tyres and d.axles.front and dt>0 and dt<=.12 and not d.locked and not d.urgent then
    local a=d.axles
    audit=d.auditBuffer or {}
    d.auditBuffer=audit
    audit.dt,audit.gas,audit.brake,audit.out=dt,0,0,nil
    audit.front,audit.rear=a.front<a.rear,a.rear<a.front
    audit.soft,audit.reopen=(a.soft or 0)>0,a.corrected
  end
  if b>0 then
    local tau=reserve< -3 and .018 or d.brake<.035 and .045 or .105
    if audit then
      local alt=d.trimFrom and abs(b-d.force052/d.stopping)<1e-6 and d.trimFrom or b
      audit.brake=min(brake/d.stopping,d.brake+(alt-d.brake)*(1-math.exp(-dt/tau)))
    end
    b=min(brake/d.stopping,d.brake+(b-d.brake)*(1-math.exp(-dt/tau)))
  elseif g>0 then
    if audit then
      local cap=max(uncutPower,power)/d.thrust
      local alt=min(uncapped,cap)
      audit.gas=min(cap,d.gas+(alt-d.gas)*(1-math.exp(-dt/(alt<d.gas and .045 or .095))))
      if audit.gas>.998 and cap>=1 then audit.gas=1 end
    end
    local tau=g<d.gas and .045 or .095
    g=min(power/d.thrust,d.gas+(g-d.gas)*(1-math.exp(-dt/tau)))
    if g>.998 and power>=d.thrust then g=1 end
  elseif d.brake>0 and reserve<2 then
    b=d.brake*math.exp(-dt/.055)
    if b<.012 then b=0 end
  end
  if audit then audit.plannedGas,audit.plannedBrake=g,b end
  -- Sustained outward motion despite turning in, together with tyre
  -- stress, calls for unloading. A parallel wide line does not.
  local push=clamp(((d.diverging or 0)-.5)/2,0,1)*clamp((d.slip-1.02)/.42,0,1)
  if push>0 and c.v>8 then
    g=g*(1-push)
    b=max(b,push*min(.32,ax*.42/d.stopping))
    if b>0 then g=0 end
  end
  -- Return some longitudinal grip as the car starts to rotate.
  -- The onset guard alone misses a slide under sustained braking.
  if b>0 and c.v>8 then b=b*clamp(1-max(0,abs(d.beta or 0)-.03)/.045,0,1) end
  local why=b>0 and 'brake' or g==0 and 'coast' or g<.99 and 'balance' or 'power'
  local error=abs(d.pathError or d.error)
  if error>1.6 or d.slip>1.12 then
    g=g*clamp(1-.48*max(0,error-1.6)-1.3*max(0,d.slip-1.12),c.v<6 and .36 or 0,1)
    why='tracking'
  end
  if d.corner then
    local h=d.corner.cells[math.floor(c.s%1*t.length/5)]
    if h and h.action=='traction' and g>0 and h.lap~=d.lap and c.spin>.035 then
      g=g/(1+12*h.loss*c.spin)
      why='traction'
    end
  end
  if c.pit then
    g,b,why=min(g,max(0,(12-c.v)*.4)),max(b,clamp((c.v-12)*.3,0,.8)),'pit'
  end
  if audit and audit.plannedGas==g and audit.plannedBrake==b and not c.pit and c.v>=5 then
    d.axles.audit=audit
  end
  d.reserve,d.engine,d.coast=reserve,engine,loss+engine
  d.limit,d.plannedLimit,d.risk=why,t.policy,t.p[i].risk
  d.preview,d.envelope,d.factor,d.target=max(0,q.at),sqrt(q.corner),factor,0
  d.requestedAccel=g*d.thrust-b*d.stopping-loss-engine*(1-g)
  return g,b
end
-- Reuse two recent clean attempts without promoting either to a baseline.
function M.warm(m,temp,grip,base)
  if m.ref or #m.laps<2 or not temp or not grip then return base end
  local a,b=m.laps[#m.laps-1],m.laps[#m.laps]
  for _,r in ipairs({a,b}) do
    if abs(r.temp-temp)>6 or abs(r.grip-grip)>.02 then return base end
  end
  if b.ms>a.ms*1.01 or abs(b.pace-a.pace)>.05 then return base end
  return max(base,min(1.03,a.pace,b.pace))
end
return M
