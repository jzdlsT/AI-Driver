-- AC game driver. Horizontal world coordinates (X,Z), metres, seconds, m/s.
local D = {}
local abs, sqrt, min, max, floor = math.abs, math.sqrt, math.min, math.max, math.floor
local function clamp(v, a, b) return min(b,max(a,v)) end
local function near(v,target,rise,fall,dt)
  return v+clamp(target-v,-fall*dt,rise*dt)
end
local function check(v)
  assert(type(v)=='number' and v==v and abs(v)<1e7,'Invalid telemetry')
  return v
end

local Response=require('./response')
local speed=require('./speed_plan')
local dynamics=require('./dynamics')
local Practice=require('./practice')
local corridor=require('./corridor')
local maneuver=require('./maneuver')
local Local=require('./local_policy')
local Approach=require('./approach')
function D.plan(t,pace)
  if t.policy=='self' then
    t.pace=nil
    for i=0,t.n-1 do
      t.p[i].risk=0
    end
    return
  end
  speed.plan(t,pace)
end

-- A replacement route provider only needs the build() contract.
function D.build(length,sample,vehicle,planner)
  return (planner or require('./racing_line')).build(length,sample,vehicle,D.plan)
end

function D.new(t,pace)
  D.plan(t,pace)
  return {t=t,steer=0,gas=0,brake=0,pace=pace,progress=0,peakError=0,
    peakSlip=0,time=0,stall=0,integral=0,elapsed=0}
end

-- Project to the local line segment, never jump across an adjacent hairpin.
local function project(d,c,span)
  local t=d.t
  local best,idx,frac,err=math.huge,0,0,0
  local origin=d.index or floor(c.s*t.n)
  local window=d.index and min(60,9+floor(span*c.v/t.step)) or 35
  local function scan(first,last)
  for j=first,last do
    local i=j%t.n
    local a,b=t.p[i],t.p[(i+1)%t.n]
    local dx,dz=b.x-a.x,b.z-a.z
    local x,z=c.x-a.x,c.z-a.z
    local u=clamp((dx*x+dz*z)/(a.ds*a.ds),0,1)
    local e=(x-u*dx)^2+(z-u*dz)^2
    if a.y and c.y then e=e+((a.y+(b.y-a.y)*u-c.y)*1.5)^2 end
    if e<best then
      best,idx,frac,err=e,i,u,(-dz*x+dx*z)/a.ds
    end
  end
  end
  scan(origin-window,origin+window)
  if best>4 and d.index then
    local spline=floor(c.s*t.n)
    scan(spline-18,spline+18)
  end
  -- Spline progress can freeze off track. Reacquire once using world coordinates.
  if best>36 and (not d.index or d.rescan) then scan(0,t.n-1) end
  d.rescan=false
  local here=idx+frac
  if d.last then
    local delta=((here-d.last+t.n/2)%t.n-t.n/2)*t.step
    -- A Windows focus change can advance physics farther than the local
    -- search window. An aligned, on-road reacquisition is not a grass exit.
    local travelled=span*(c.v+(d.lastV or c.v))*.5
    local plausible=span<=.85 and delta>=0 and abs(delta-travelled)<max(4,travelled*.35)
    if abs(delta)<12 or plausible then d.progress=d.progress+delta end
    -- Match the experiment clock on verified small advances across a
    -- timing beam, even below the usual twelve-metre search threshold.
    if abs(delta)>=12 or span>.22 or (span>.20 and plausible) then
      local from,to=t.p[idx],t.p[(idx+1)%t.n]
      local heading=((to.x-from.x)*c.fx+(to.z-from.z)*c.fz)/from.ds
      local aligned=best<2.25 and c.out==0 and heading>.94 and not c.unstable
        and (not c.gear or c.gear>=1) and (c.forward or 0)>=0
      if aligned and not d.discontinuity and span<=.85 and delta>=-.5 and delta<65 then
        d.gap={metres=delta,seconds=span,verified=plausible}
        d.window,d.prevX,d.coasting,d.committed,d.beta=nil,nil,nil,false,0
        d.gapTime=.2
        d.verifiedClock=plausible and not d.mixed
        d.mixed=true
        if not plausible then d.dirty=true end
      else d.discontinuity=true end
    end
  end
  d.last,d.index,d.error,d.lastV=here,idx,err,c.v
  d.peakError=max(d.peakError,abs(err))
  return idx,frac,sqrt(best)
end

local function pedals(d,gas,brake,dt)
  -- Apply lock relief even during rejoin, with faster pressure release
  -- for a sustained lock. Standstill holding is unaffected.
  if d.locked then
    local cap=clamp(1-3.5*(d.locked-.12),.08,.95)
    brake=min(brake*cap,max(.015,d.brake-.9*dt))
  end
  if brake>0 then
    d.gas=near(d.gas,0,5,5,dt)
    d.brake=near(d.brake,d.gas>0 and 0 or brake,3.2,3.6,dt)
  else
    d.brake=near(d.brake,0,4,3.6,dt)
    d.gas=near(d.gas,d.brake>0 and 0 or gas,1.9,3.6,dt)
  end
end

local function ahead(t,i,u,metres)
  local left=metres+u*t.p[i].ds
  while left>t.p[i].ds do
    left=left-t.p[i].ds
    i=(i+1)%t.n
  end
  local a,b=t.p[i],t.p[(i+1)%t.n]
  local f=left/a.ds
  return a.x+(b.x-a.x)*f,a.z+(b.z-a.z)*f,t.policy~='self' and a.v+(b.v-a.v)*f or nil,a,i
end

-- Local frame: forward and positive steering. A low hit on a gentle incline
-- needs a second ray above it. Never infer free space from a missing normal.
function D.scan(ray,vehicle)
  local halfLength=vehicle and vehicle.halfLength or 1.95
  local halfWidth=vehicle and vehicle.halfWidth or .8
  local ground=0
  local function probe(x,z,dx,dz,length)
    local hit,ny=ray(x,z,dx,dz,length,0)
    if hit<0 then return length end
    if not ny or ny<.92 then return hit end
    ground=ground+1
    local upper,up=ray(x,z,dx,dz,length,.45)
    if upper>=0 and (not up or up<.92) then return upper end
    -- Unseen terrain behind the crest. Creep and recheck as the car pitches.
    return min(length,hit+3,upper>=0 and upper+1.6 or length)
  end
  local function axial(sign)
    local limit=10
    for k=-1,1 do
      limit=min(limit,max(0,probe(0,k*halfWidth,sign,0,12)-halfLength))
    end
    return limit
  end
  local front,rear=axial(1),axial(-1)
  local function exit(sign)
    local limit=7
    for k=-1,1 do
      limit=min(limit,probe(halfLength-.15,k*halfWidth,.8,.6*sign,7))
    end
    return limit
  end
  local left,right=exit(-1),exit(1)
  return front,rear,left,right,ground
end

-- Keep rescue separate from the game verdict. Approach at a shallow angle,
-- stop before changing direction, and only reverse with rear clearance.
local function recover(d,c,dt,i,u,offset,alignment)
  local r=d.recovery
  if not r then
    r={elapsed=0,aligned=0,blocked=0,attempts=0,reverse=0,turn=d.error>0 and -1 or 1,
      closest=offset,lastGain=0}
    d.recovery,d.dirty,d.integral,d.accel=r,true,0,0
  end
  r.elapsed=r.elapsed+dt
  if offset<r.closest-.55 then r.closest,r.lastGain=offset,r.elapsed end
  d.hillLaunch=nil
  d.time=d.time+dt
  d.slip=c.slip
  d.gearRequest=0
  local front,rear,left,right,ground=math.huge,0
  if c.clearance then front,rear,left,right,ground=c.clearance() end
  r.front,r.rear,r.left,r.right,r.ground=front,rear,left,right,ground
  local here=d.t.p[i]
  local inside=d.t.policy=='self' and here.freeLo and d.error>here.freeLo+.3 and d.error<here.freeHi-.3
    and alignment>.985 and abs(d.error-(r.previous or d.error))<dt*1.5
  r.previous=d.error
  local roadClear=c.out==0 and (offset<1.35 or inside) and alignment>.94 and not c.unstable
    and (c.gear or 1)>0 and r.reverse==0 and front>3 and (c.forward or 0)>-.12
  if r.reverse==0 and (c.forward or 0)<-1.6 then r.arrest=true end
  if (c.forward or 0)>-.12 or r.reverse>0 or c.gear==-1 then r.arrest=false end
  r.aligned=roadClear and r.aligned+dt or 0
  if r.aligned>=.5 then
    d.recovery,d.mode,d.stall,d.discontinuity=nil,nil,0,false
    d.rescue=false
    d.merging,d.prevX,d.prevZ=true,nil,nil
    return d
  end
  local tx,tz=ahead(d.t,i,u,clamp(6+offset*.70,6,22))
  if d.t.policy=='self' then tx,tz=maneuver.rejoin(d,c,i,r,alignment,offset,tx,tz) end
  local x,z=tx-c.x,tz-c.z
  local straight=x*c.fx+z*c.fz
  local side=-x*c.fz+z*c.fx
  local steer=clamp(side*1.6/max(1,sqrt(x*x+z*z)),-.86,.86)
  if straight<0 then
    if r.reverse==0 and abs(side)>2 then r.turn=side>0 and 1 or -1 end
    steer=r.turn*.88
  end
  local target=alignment<.4 and 3 or (c.out>0 and 4.5 or 6)
  local mode='Rejoin'
  local function chooseTurn()
    if left and right and abs(right-left)>1 then return right>left and 1 or -1 end
    if abs(steer)>.15 then return steer>0 and 1 or -1 end
    return r.turn
  end
  -- Keep the selected exit while clearing a barrier. Re-evaluate a closed
  -- exit, but don't oscillate between similarly open sides on each frame.
  if left and right and r.reverse==0 and c.gear~=-1 and not c.unstable then
    if not r.exit and front<4.5 and max(left,right)>front+1 and max(left,right)>2.5 then
      r.exit=chooseTurn()
    end
    if r.exit then
      local room=r.exit>0 and right or left
      if room<1.25 or front>5.5 then r.exit=nil
      else steer,target=.82*r.exit,min(target,2.2) end
    end
  end
  if c.unstable or offset>70 or r.elapsed-r.lastGain>32 or r.elapsed>75 or (r.attempts>=3 and front<1.15) then
    target,steer,mode=0,0,'Stopped'
    r.stranded=(r.stranded or 0)+dt
    if c.v<.7 and r.stranded>1.5 then d.rescue=true end
  elseif r.reverse>0 then
    mode='Backing'
    local loss=abs(d.error)-r.startError
    local room=r.turn>0 and right or left
    if rear<1 or r.reverse>=5 or r.backTime>6 or loss>1.6
      or (room and front>3.4 and room>4 and r.reverse>1.2) then r.braking=true end
    steer=-r.turn*.72
    if r.braking then
      target=0
      if c.v<.3 then
        r.reverse,r.attempts=0,r.attempts+1
        if room and room>2.5 and front<5.5 then r.exit=r.turn end
        if loss>1 then r.failedTurn,r.failedAt=r.turn,abs(d.error) end
      end
    elseif c.gear~=-1 then
      target=0
      if c.v<.3 then d.gearRequest=-1 end
    else
      target=min(2,rear*.7,loss>.7 and 1 or 2)
      r.reverse=r.reverse+max(0,-(c.forward or -c.v))*dt
    end
    r.backTime=r.backTime+dt
  elseif c.gear==-1 or (c.gear==0 and r.attempts>0) then
    target,steer,mode=0,0,'Stop for first'
    if c.v<.3 then d.gearRequest=1 end
  elseif r.arrest or ((c.forward or 0)<-.2 and rear<1.5 and c.clearance) then
    target,steer,mode=0,0,'Arrest roll'
    r.hill=true
  else
    -- A positive gear with negative velocity is rollback. Keep first engaged
    -- and build torque instead of alternating shift/brake at a speed threshold.
    if c.gear==1 and ((c.forward or 0)<-.12 or (c.out>0 and c.v<.35)) then r.hill=true end
    if (c.forward or 0)>2 then r.hill=nil end
    target=min(target,sqrt(max(0,4*(front-.85))))
    if front<1.15 then target=0 end
    if c.v<.4 and (target==0 or d.gas>.22) then r.blocked=r.blocked+dt
    else r.blocked=0 end
    if r.blocked>1.4 and rear>2.5 and r.attempts<3 then
      local turn=chooseTurn()
      if r.failedAt and abs(d.error)>r.failedAt-1 and turn==r.failedTurn then
        local other=turn==1 and left or (turn==-1 and right)
        if other and other>2.5 then turn=-turn
        else target,turn=0,nil end
      end
      if not turn then
        if r.blocked>4 then d.rescue=true end
      else
        r.turn,r.startError,r.braking,r.exit=turn,abs(d.error),false,nil
        r.reverse,r.backTime,r.blocked=.01,0,0
        target=0
      end
    elseif r.blocked>4 then d.rescue=true end
  end
  if c.v>8 then
    if d.t.policy=='self' then
      local a,b=d.t.p[i],d.t.p[(i+1)%d.t.n]
      local heading=((b.x-a.x)*c.fz-(b.z-a.z)*c.fx)/a.ds
      local cap=clamp(26*c.grip/(c.v*c.v),.025,.16)
      steer=clamp(steer*.4-heading*.75,-cap,cap)
    else steer=clamp(steer,-.16,.16) end
  end
  d.steer=near(d.steer,steer,1.7,1.7,dt)
  d.mode,d.target=mode,target
  local gas=clamp((target-c.v)*.24+.09,0,r.reverse>0 and .28 or .41)
  if d.t.vehicle then gas=gas*3.6/(d.t.vehicle.thrust or 3.6) end
  if r.hill and c.gear==1 and r.reverse==0 and target>1 and front>2.5 and (c.forward or 0)<1.6 then
    d.hillLaunch=true
    local demand=clamp(.29-.12*(c.forward or 0),.18,.43)
    gas=max(gas,demand)
    if (c.forward or 0)>1 and (c.launchSpin or c.spin)>.22 then gas=min(gas,.16) end
  end
  local brake=clamp((c.v-target)*.12,0,.68)
  if target==0 then gas,brake=0,max(.38,brake) end
  if c.unstable then gas=0 end
  pedals(d,gas,brake,dt)
  return d
end

function D.step(d,c,dt)
  if d.axles then d.axles.audit=nil end
  assert(check(dt)>0,'Frame gap')
  for _,k in ipairs({'x','z','fx','fz','s','v','slip','grip','out','spin'}) do check(c[k]) end
  assert(c.v>=0 and c.v<150,'Invalid speed')
  d.locked=c.v>6 and (c.lockSlip or 0)>.14 and c.lockSlip or nil
  local span=dt
  if c.clock and d.prevClock and c.clock>d.prevClock then
    span=max(span,(c.clock-d.prevClock)/1000)
  end
  d.prevClock=c.clock
  if span>.22 then d.rescan=true dt=min(dt,.05) end
  local t=d.t
  local i,u,offset=project(d,c,span)

  local a,b=t.p[i],t.p[(i+1)%t.n]
  local alignment=((b.x-a.x)*c.fx+(b.z-a.z)*c.fz)/a.ds
  if d.gap or d.recovery or d.finishing or span>.12 then Approach.reset(d) end
  Practice.restore(d.trials,d,c,dt,alignment,span)
  if d.finishing then
    local steer=maneuver.stop(d,c,i,alignment)
    d.steer=near(d.steer,steer,1.65,1.65,dt)
    d.gas,d.target,d.limit,d.gearRequest=0,0,'finish',nil
    local pressure=c.v<1 and .55 or clamp(.45*sqrt(max(.12,c.grip)),.15,.55)
    if c.v>5 and not c.unstable then
      local lat=abs(c.lat or 0)/max(1,c.grip*(t.vehicle and t.vehicle.lateral or 7))
      pressure=pressure*clamp(1-lat*.56,.4,1)
    end
    pedals(d,0,pressure,dt)
    d.time=d.time+dt
    return d
  end
  local look=clamp(4.8+c.v*.40,6,20)
  if t.policy=='self' and not c.pit and not d.recovery and c.out==0 and (not d.merging or d.replanned) then
    look=Approach.guide(d,c,i,dt,look)
  else d.hx,d.longView,d.look,d.yawTrim=nil,nil,nil,nil end
  local tx,tz,_,_,last=ahead(t,i,u,look)
  local x,z=tx-c.x,tz-c.z
  -- A momentary wheel count does not prove a spin or invalidate a lap.
  -- A sustained departure needs recovery even in an unrestricted session.
  -- Race control decides validity. A usable alternative line, including
  -- three wheels outside, is not a reason to enter the recovery state.
  d.departure=c.out==4 and (d.departure or 0)+dt or 0
  if d.recovery or d.discontinuity or (c.out==4 and offset>5 and (c.v<2 or t.policy=='self' and offset>8)) or d.departure>=.35 or c.unstable or c.gear==-1
    or alignment<.25 or x*c.fx+z*c.fz<=0 or d.stall>=3 or (c.forward and c.forward<-.8) then
    d.merging,d.pathError,d.diverging=nil,nil,nil
    Approach.reset(d)
    d.window,d.limit,d.risk=nil,'recovery',0
    return recover(d,c,dt,i,u,offset,alignment)
  end
  if t.policy=='self' or t.policy=='entry' or t.policy=='rollout' then
    tx,tz=corridor.aim(d,c,i,last,look,tx,tz)
    tx,tz=Local.aim(d,c,i,last,look,tx,tz)
    x,z=tx-c.x,tz-c.z
  end
  local right=-x*c.fz+z*c.fx
  local curvature=2*right/max(1,x*x+z*z)
  -- Pure pursuit plus feed-forward to compensate road car understeer.
  local cfg=t.vehicle
  local demand=math.atan((cfg and cfg.wheelbase or 2.30)*curvature)/(cfg and cfg.lock or .52)
    *(1+min(.55,(cfg and cfg.understeer or .00055)*c.v*c.v))
  -- The envelope limits front-wheel angle. A short steering rack needs
  -- more normalized input for exactly the same road-wheel deflection.
  local angleScale=.52/(cfg and cfg.lock or .52)
  -- Allow enough road-wheel angle to turn at low speed. Scale the
  -- curvature term by wheelbase and lateral force instead of rack travel.
  local angleBudget=22
  if t.policy=='self' or t.policy=='entry' or t.policy=='rollout' then
    angleBudget=max(angleBudget,(cfg.wheelbase or 2.30)*(cfg.lateral or 6.2)*1.17/.52)
  end
  local cap=min(.96,clamp(angleBudget/max(1,c.v*c.v)+.14,.18,.92)*angleScale)
  if t.policy=='self' or t.policy=='entry' or t.policy=='rollout' then
    -- Estimate sideslip from motion in the road plane, independently of SDK axes.
    if d.prevX and c.v>8 then
      local vx,vz=c.x-d.prevX,c.z-d.prevZ
      local f=c.fx*vx+c.fz*vz
      if f>.001 and f<2*c.v*dt then
        local beta=clamp((vz*c.fx-vx*c.fz)/f,-.24,.24)
        d.beta=(d.beta or 0)+(beta-(d.beta or 0))*(1-math.exp(-dt/.055))
        local trim=math.max(0,abs(d.beta)-.055)
        demand=demand+clamp(trim*(d.beta>0 and 1 or -1)*.96/(cfg.lock or .52),-.32,.32)
      end
    else d.beta=0 end
    d.prevX,d.prevZ=c.x,c.z
  end
  if t.policy=='self' and d.look then demand=Approach.damp(d,c,i,demand,cfg) end
  demand=clamp(demand,-cap,cap)
  local rate=clamp(max(.85,2.4-c.v*.035)*angleScale,.85,2.2)
  d.steer=near(d.steer,d.steer+(demand-d.steer)*(1-math.exp(-dt/.095)),rate,rate,dt)
  local thrust,stopping
  if t.policy=='self' then
    local kmh=floor(c.v*3.6+.5)
    thrust,stopping,d.overrun,d.trustGas,d.trustBrake,d.trustCoast,d.driveSD,d.brakeSD=
      Response.predict(d.trials and d.trials.model or t.dash.model,kmh,c.gear or 0,d.steer,cfg.thrust,cfg.braking)
  else
    if cfg and not t.freeze then speed.observe(d,c,dt,cfg) end
    thrust,stopping=speed.forces(cfg or {},c.v,c.gear)
  end
  d.thrust,d.stopping=thrust,stopping
  local surface=clamp(c.grip,.35,1)
  d.peakSlip=max(d.peakSlip,c.slip)
  d.slip=(d.slip or 0)+(c.slip-(d.slip or 0))*(1-math.exp(-dt/.12))
  local gas,brake
  if t.policy=='self' or t.policy=='entry' or t.policy=='rollout' then
    gas,brake=dynamics.step(d,c,dt,i,u)
  else
    local preview=1+c.v*.34
    local _,_,v,point=ahead(t,i,u,preview)
    local _,_,nextV=ahead(t,i,u,preview+5)
    local reduction=clamp(1-.12*max(0,abs(d.error)-1.4)-.10*max(0,d.slip-1.05),.50,1)
    local factor=sqrt(surface)*reduction*(d.condition or 1)
    d.target,d.limit,d.risk=v*factor,point.limit,point.risk
    d.preview,d.envelope,d.factor,d.plannedLimit=preview,v,factor,point.limit
    if reduction<.999 then d.limit='tracking' end
    if c.pit then d.target,d.limit=min(d.target,12),'pit' end
    local dv=d.target-c.v
    d.integral=clamp(d.integral+dv*dt,-1,1)
    local ff=min(0,(nextV*nextV-v*v)*factor*factor/10)
    local resistance=.18+.00038*c.v*c.v
    local requested=clamp(2.1*dv+.25*d.integral+resistance+ff,-stopping,thrust)
    d.feedback,d.feedforward,d.requestedAccel=2.1*dv+.25*d.integral,ff,requested
    local tau=requested < -3 and .055 or .13
    d.accel=(d.accel or 0)+(requested-(d.accel or 0))*(1-math.exp(-dt/tau))
    local accel=abs(d.accel)<.15 and 0 or d.accel
    gas=clamp(accel/thrust,0,1)
    if gas>.999 then gas=1 end
    brake=clamp(-accel/stopping,0,.98)
  end
  if gas>0 and c.spin>.09 and not (t.policy=='self' and c.v<5) then
    gas=gas*clamp(1-3.5*(c.spin-.09),.05,1)
    d.limit='traction'
  elseif brake>0 and (c.lockSlip or 0)>.14 then
    d.limit='lock'
  end
  if (d.gapTime or 0)>0 then
    d.gapTime=max(0,d.gapTime-dt)
    gas=min(gas,.35)
  end
  if t.policy=='self' and c.v<5 then
    -- Feedback instead of fixed pedal clipping. At standstill the slip
    -- ratio is ill-conditioned. Fade into ordinary traction control.
    local blend=clamp((c.v-.35)/2,0,1)
    local wheelspin=max(0,(c.launchSpin or 0)-.09)
    gas=gas/(1+blend*wheelspin*6)
    d.limit='launch'
  elseif c.v<3 then gas,d.limit=min(gas,cfg and cfg.launch or .54),'launch' end
  local z=d.axles and d.axles.audit
  if z and z.plannedGas==gas and z.plannedBrake==brake and not d.locked then
    local beforeGas,beforeBrake=z.gas,z.brake
    z.gas,z.brake=d.gas,d.brake
    pedals(z,beforeGas,beforeBrake,dt)
  else z=nil end
  pedals(d,gas,brake,dt)
  if z then z.out,z.stop=d.gas,d.brake end
  d.stall=(c.v<.45 and d.gas>.20) and d.stall+dt or 0
  d.time=d.time+dt
  check(d.steer) check(d.gas) check(d.brake)
  return d
end
return D
