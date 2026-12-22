-- Assetto Corsa adapter. No writes to car, controls, planner or learned profile.
local G=require('./grip')
local O={}
-- CSP stops accepting log lines after roughly 20 000 entries. Share one
-- bounded budget among all handovers, leaving space for faults and crossings.
local remaining=8500
function O.resetBudget() remaining=8500 end
local fields={'seq','ms','dt','lap','s','v','gear','rpm','gasCmd','brakeCmd','steerCmd','gas','brake',
  'steerDeg','latG','longG','yaw','grip','fuel','compound','tcMode','absMode','tc','abs','out','valid',
  'preview','envelope','factor','target','feedback','feedforward','request','limit','plan','error',
  'reason','frontLoad','rearLoad','frontNd','rearNd','spin','lock','usedG','decel','support','lo','hi','v200','m200',
  'roadTemp','wetness','autoShift','worldX','worldY','worldZ','headingX','headingZ','vxLocal','vzLocal','reserve','coast','engine','shapeGain'}
local wheel={'omega','radius','ratio','angleDeg','nd','load','surface','travel','temp','pressure','section'}
local header=table.concat(fields,',')
for _,pos in ipairs({'FL','FR','RL','RR'}) do
  for _,key in ipairs(wheel) do header=header..','..pos..'_'..key end
end
local function token(v)
  if G.finite(v) then return ('%.12g'):format(v) end
  if type(v)=='boolean' then return v and '1' or '0' end
  if type(v)=='string' then return (v:gsub('[^%w_.%-]','_')) end
  return ''
end
local function row(x)
  local out={}
  for _,key in ipairs(fields) do out[#out+1]=token(x[key]) end
  for i=1,4 do
    for _,key in ipairs(wheel) do out[#out+1]=token(x.w[i][key]) end
  end
  return table.concat(out,',')
end
local function read(a)
  return {omega=a.angularSpeed,radius=a.tyreLoadedRadius,ratio=a.slipRatio,angleDeg=a.slipAngle,
    nd=a.ndSlip,load=a.load,surface=a.surfaceGrip,travel=a.suspensionTravel,temp=a.tyreCoreTemperature,
    pressure=a.tyrePressure,section=a.surfaceSectionIndex}
end
function O.new(t,tyre,goal)
  -- Allocate by planned attempt including the initial partial lap.
  local laps=(goal or 0)>0 and goal+1 or 0
  local budget=remaining>=8000 and math.floor(remaining*.60) or remaining
  return {model=G.new(),count=0,budget=budget,interval=.045,laps=laps,length=t.length or 4000,car=token(t.carID),track=token(t.layout),tyre=token(tyre),
    drive=t.vehicle.drive,label='等待数据'}
end
function O.close(o,why)
  if o and o.started and not o.closed then
    o.closed=true
    ac.log('AD40|END|'..o.count..'|'..token(why))
  end
end
local function emit(o,x)
  if o.closed then return end
  if remaining<=0 then o.closed=true return end
  if o.count>=o.budget then O.close(o,'stint_capacity') return end
  -- A source without lap timing gets the time-based fallback. An
  -- explicit zero interval requests all samples for offline validation.
  local interval=o.interval
  if x.lap~=nil and interval>0 then
    if not o.rows or x.lap~=o.lap then
      o.lap=x.lap
      o.left=math.max(1,(o.left or o.laps+1)-1)
      o.quota=math.max(1,math.floor(math.min(remaining,o.budget-o.count)/(o.laps>0 and o.left or 12)))
      o.rows,o.dense,o.untilMs=0,0,nil
      o.interval=math.max(.045,o.length/26/o.quota)
    end
    local burst=x.fault or (x.out or 0)>0 or (x.brakeCmd or 0)>.05 or x.reason=='shift'
    interval=math.max(.045,o.interval*math.max(.55,26/math.max(6,x.v or 0))*(burst and .75 or 1.25))
    -- Keep short prediction windows scoreable even when ordinary
    -- telemetry is sparse. Reserve most samples for the rest of the lap.
    if x.ms and o.dense+6<=o.quota*.25 and x.v200 and (not o.untilMs or x.ms>o.untilMs+900) then
      o.untilMs=x.ms+300
    end
    if o.untilMs and x.ms and x.ms<=o.untilMs and o.dense<o.quota*.25 then
      interval=.045
      if (o.elapsed or 0)>=interval then o.dense=o.dense+1 end
    end
    if o.rows>=o.quota then return end
  end
  if (o.elapsed or 0)<interval and o.started then return end
  o.rows=(o.rows or 0)+1
  o.elapsed=0
  if not o.started then
    ac.log('AD40|BEGIN|'..o.car..'|'..o.track..'|'..o.tyre..'|'..o.drive)
    ac.log('AD40|FIELDS|'..header)
    o.started=true
  end
  o.count=o.count+1
  x.seq=o.count
  ac.log('AD40|ROW|'..row(x)..'|')
  remaining=remaining-1
  if remaining==0 then O.close(o,'capacity') end
end
function O.sample(o,d,car,sim,input,dt)
  o.elapsed=(o.elapsed or 0)+dt
  local skip=d.finishing and 'finish' or (d.pit or d.pitRequest) and 'pit'
    or (d.recovery or d.resetWait or d.mode) and 'recovery'
    or d.shiftFault and 'shift-fault'
    or (d.throttleOverride>0 or d.brakeOverride>0) and 'override'
    or (d.shift or input.gearUp or input.gearDown) and 'shift'
    or d.changed and 'surface' or car.wheelsOutside>0 and 'edge' or nil
  local a,y=car.acceleration,car.localAngularVelocity
  local p,f,vel=car.position,car.look,car.localVelocity
  local x={ms=car.timestamp,dt=dt,lap=car.lapCount,s=car.splinePosition,v=car.speedMs,gear=car.gear,
    rpm=car.rpm,gasCmd=input.gas,brakeCmd=input.brake,steerCmd=input.steer,gas=car.gas,brake=car.brake,
    steerDeg=car.steer,latG=a and a.x,longG=a and a.z,yaw=y and y.y,grip=sim.roadGrip,fuel=car.fuel,
    compound=car.compoundIndex,tcMode=car.tractionControlMode,absMode=car.absMode,
    tc=car.tractionControlInAction,abs=car.absInAction,out=car.wheelsOutside,valid=car.isLapValid,
    roadTemp=sim.roadTemperature,wetness=sim.rainWetness,autoShift=car.autoShift,
    worldX=p and p.x,worldY=p and p.y,worldZ=p and p.z,headingX=f and f.x,headingZ=f and f.z,
    vxLocal=vel and vel.x,vzLocal=vel and vel.z,limit=d.limit,error=d.error,drive=o.drive,exclude=skip,w={}}
  if not (d.finishing or d.pit or d.pitRequest or d.recovery or d.resetWait or d.mode) then
    x.preview,x.envelope,x.factor,x.target=d.preview,d.envelope,d.factor,d.target
    if d.reserve then
      x.target=nil
      x.reserve,x.coast,x.engine=d.reserve,d.coast,d.engine
      x.shapeGain=d.t.p[d.index].learned
    end
    x.feedback,x.feedforward,x.request,x.plan=d.feedback,d.feedforward,d.requestedAccel,d.plannedLimit
  end
  for i=1,4 do x.w[i]=read(car.wheels[i-1]) end
  local r=G.step(o.model,x)
  x.fault=d.shiftFault or d.recovery~=nil
  x.reason,x.usedG,x.spin,x.lock=r.reason,r.used,r.spin,r.lock
  if r.front then x.frontLoad,x.frontNd=r.front.load,r.front.stress end
  if r.rear then x.rearLoad,x.rearNd=r.rear.load,r.rear.stress end
  x.decel,x.support,x.lo,x.hi,x.v200,x.m200=r.decel,r.support,r.lo,r.hi,r.v200,r.m200
  o.label=r.v200 and ('0.2s %.1f km/h  n=%d'):format(r.v200*3.6,r.support)
    or ('预测未知 / %s'):format(r.reason)
  emit(o,x)
end
return O
