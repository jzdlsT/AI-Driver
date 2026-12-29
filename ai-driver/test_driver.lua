package.path='./AIDriver/?.lua;'..package.path
local D=require('driver')
dofile('test_racing_line.lua')
dofile('test_pedals.lua')
local track=D.build(length,function(v)
  return table.unpack(points[math.floor(v*#points+.5)%#points+1])
end)
for _,hz in ipairs({30,60,144}) do
  local dt=1/hz
  local d=D.new(track,1)
  local a,b=track.p[0],track.p[1]
  local h=math.atan(b.z-a.z,b.x-a.x)
  local c={x=a.x,z=a.z,fx=math.cos(h),fz=math.sin(h),v=0,s=0,grip=1,spin=0,slip=0,out=0}
  local laps,peak,steer=0,0,0
  for k=1,hz*500 do
    D.step(d,c,dt)
    assert(math.abs(d.steer-steer)<=2.21*dt and d.gas*d.brake==0)
    steer=d.steer
    local acc=3.6*d.gas-9.5*d.brake-.45-.0005*c.v^2
    c.v=math.max(0,c.v+dt*acc)
    peak=math.max(peak,c.v*3.6)
    h=h+dt*c.v*math.tan(steer*.52/(1+.00055*c.v*c.v))/2.30
    c.fx,c.fz=math.cos(h),math.sin(h)
    c.x,c.z=c.x+c.fx*c.v*dt,c.z+c.fz*c.v*dt
    if d.progress>=(laps+1)*length then
      laps=laps+1
      if laps==2 then break end
    end
  end
  print(('MODEL ONLY %d Hz laps=%d length=%.1f peak=%.1f km/h max error=%.2f m'):format(hz,laps,length,peak,d.peakError))
  assert(laps==2 and d.peakError<3)
  c.out=4
  for i=1,math.ceil(.4*hz) do D.step(d,c,dt) end
  assert(d.recovery and d.dirty)
  c.out=0
  D.step(d,c,.4)
  assert(d.recovery and d.dirty)
end
-- Exercise the actual UI activation, pedal override and handover with a mocked CSP.
script={}
local sim={isOnlineRace=false,carsCount=1,raceSessionType=4,trackLengthM=length,isWindowForeground=true,isLive=true,roadGrip=1}
local car={physicsAvailable=true,isAIControlled=false,gear=1,gas=0,brake=0,wheelsOutside=0,splinePosition=0,
  wheels={},acceleration={x=0},speedMs=0,speedKmh=0,steer=0,lapCount=0,position=track.p[0],autoShift=true,autoClutch=true}
for i=0,3 do car.wheels[i]={load=2700,ndSlip=0,surfaceGrip=1,slipRatio=0} end
car.look={x=(track.p[1].x-track.p[0].x)/track.p[0].ds,z=(track.p[1].z-track.p[0].z)/track.p[0].ds}
local controls,logs,callbacks={},{},{}
local function noop() end
local function sample(s) return points[math.floor(s*#points+.5)%#points+1] end
ac={getSim=function() return sim end,getCar=function() return car end,SessionType={Hotlap=4,Practice=1},
  onRelease=function(fn) callbacks.close=fn end,
  onCarJumped=function(idx,fn) assert(idx==0) callbacks.jump=fn end,
  onSessionStart=function(fn) callbacks.reset=fn end,
  log=function(v) logs[#logs+1]=v end,hasTrackSpline=function() return true end,
  getCarID=function() return 'abarth500' end,getTrackFullID=function() return 'mock' end,
  trackProgressToWorldCoordinate=function(s) local p=sample(s) return {x=p[1],z=p[2]} end,
  getTrackAISplineSides=function(s) local p=sample(s) return {x=p[3],y=p[4]} end,
  isControllerGasPressed=function() return car.physicalGas end,
  overrideCarControls=function() return controls end}
ui={button=function() return true end,availableSpaceX=function() return 300 end,textColored=noop,
  checkbox=noop,text=noop,separator=noop,progressBar=noop,textWrapped=noop}
rgbm,vec2=noop,noop
-- Historical controls are available only to this local mock.
local file=assert(io.open('AIDriver/AIDriver.lua','r'))
local source=file:read('*a')
file:close()
local selectPolicy=assert(load(source..'\nreturn function(name) policy=name end','@AIDriver/AIDriver.lua'))()
assert(not controls.gas)
sim.isOnlineRace=true
script.windowMain()
assert(not controls.gas)
sim.isOnlineRace=false
script.windowMain()
script.update(.02)
assert(controls.gas and controls.gas>0,logs[#logs])
sim.isPaused=true
script.update(.02)
assert(controls.steer==math.huge and controls.gas==0 and controls.brake==0)
sim.isPaused=false
script.windowMain()
script.update(.02)
script.windowHidden()
assert(controls.steer==math.huge and controls.gas==0 and controls.brake==0)
print('Mocked CSP activation, online guard, pause and handover passed')

-- Change vehicle and layout in the same VM. Assert the adapter sends only
-- driven-wheel spin to the controller, including a car with no metadata.
do
  local core=require('./driver')
  local step,carID,trackID,route=core.step,ac.getCarID,ac.getTrackFullID,ac.hasTrackSpline
  local seen
  core.step=function(d,c,dt)
    seen={drive=d.t.vehicle.drive,spin=c.spin,layout=d.t.layout,id=d.t.carID,top=d.t.vehicle.top}
    return step(d,c,dt)
  end
  ac.getCarID=function() return 'ferrari_599xxevo' end
  ac.getTrackFullID=function() return 'ks_zandvoort' end
  ac.hasTrackSpline=function() return false end
  script.windowMain()
  script.update(.02)
  assert(not seen and controls.steer==math.huge)
  ac.hasTrackSpline=route
  car.speedMs=10
  car.wheels[0].slipRatio,car.wheels[3].slipRatio=.11,.32
  for _,case in ipairs({{0,'RWD',.32},{1,'FWD',.11},{2,'AWD',.32},{3,'AWD',.32},{-1,'ALL',.32}}) do
    car.tractionType=case[1]
    seen=nil
    script.windowMain()
    script.update(.02)
    assert(seen and seen.drive==case[2] and seen.spin==case[3])
    assert(seen.layout=='ks_zandvoort' and seen.id=='ferrari_599xxevo')
    assert(seen.top==nil)
    script.windowHidden()
    callbacks.reset()
  end
  car.gearCount,car.rpmLimiter,car.wheels[2].tyreRadius=6,7500,.33
  ac.INIConfig={carData=function(_,file)
    return {get=function(_,section,key,default)
      if file=='drivetrain.ini' and section=='GEARS' then
        if key=='GEAR_6' then return .92 end
        if key=='FINAL' then return 3.7 end
      end
      return default
    end}
  end}
  script.windowMain()
  script.update(.02)
  assert(math.abs(seen.top-2*math.pi*.33*7500/(60*.92*3.7))<.001)
  script.windowHidden()
  callbacks.reset()
  car.gearCount,car.rpmLimiter,car.wheels[2].tyreRadius,ac.INIConfig=nil,nil,nil,nil
  core.step,ac.getCarID,ac.getTrackFullID=step,carID,trackID
  car.speedMs,car.tractionType,car.wheels[0].slipRatio,car.wheels[3].slipRatio=0,nil,0,0
  print('Mocked CSP car/track change, no route and driven wheels passed')
end

local function released()
  assert(controls.steer==math.huge and controls.gas==0 and controls.brake==0
    and controls.requestedGearIndex==0,logs[#logs])
end
local function activate()
  car.gas,car.brake=0,0
  script.windowMain()
  script.update(.02)
  assert(controls.steer~=math.huge,logs[#logs])
end
for _,fn in ipairs({callbacks.jump,callbacks.reset,callbacks.close,script.windowMain}) do
  activate()
  fn()
  released()
end
for _,key in ipairs({'isReplayActive','isInMainMenu','isSessionFinished','isOnlineRace'}) do
  activate()
  sim[key]=true
  script.update(0)
  released()
  sim[key]=false
end
activate()
sim.isWindowForeground=false
script.update(.01)
assert(controls.steer~=math.huge and controls.gas>0)
sim.isWindowForeground=true
script.update(.01)
assert(controls.steer~=math.huge and controls.gas>0)
script.windowHidden()
released()
activate()
car.brake=.8
for i=1,5 do script.update(.02) end
released()
assert(logs[#logs]:find('Brake takeover'))
activate()
for i=1,130 do script.update(.02) end
released()
assert(logs[#logs]:find('Control input not accepted'))
print('Mocked CSP interruption, takeover and missing pedal feedback passed')
car.autoClutch,car.gear=false,0
activate()
assert(controls.requestedGearIndex==1)
car.gear=1
script.update(.02)
assert(controls.requestedGearIndex==0)
callbacks.jump()
local function place(i)
  local a,b=track.p[i%track.n],track.p[(i+1)%track.n]
  car.position=a
  car.look={x=(b.x-a.x)/a.ds,z=(b.z-a.z)/a.ds}
  car.splinePosition=i%track.n/track.n
  car.speedMs,car.speedKmh=track.step/.08,track.step/.08*3.6
end
-- Use an actual braking zone. The start line may have hundreds of
-- metres of acceleration ahead and cannot imply a brake request.
local bend=0
for i=1,track.n-1 do
  if math.abs(track.p[i].k)>math.abs(track.p[bend].k) then bend=i end
end
place(bend-math.floor(65/track.step))
car.speedMs,car.speedKmh=70,252
activate()
car.gas=.8
for i=1,12 do script.update(.02) end
assert(controls.steer~=math.huge and controls.gas==0 and controls.brake>.4)
car.physicalGas=true
for i=1,12 do script.update(.02) end
released()
assert(logs[#logs]:find('Throttle takeover'))
car.physicalGas=false
print('Neutral launch, auto-blip rejection and physical throttle takeover passed')

-- Replay a geometric loop at fixed intervals to isolate the real app's lap accounting.
local function cross(steps,increment,validLap,ms,expect)
  local before=#logs
  for i=1-steps,0 do
    place(i)
    car.gas,car.brake=controls.gas,controls.brake
    if i==0 then
      car.lapCount=car.lapCount+increment
      car.previousLapTimeMs=ms
      car.isLastLapValid=validLap
    end
    script.update(.08)
    assert(controls.steer~=math.huge,logs[#logs])
  end
  local seen=0
  for i=before+1,#logs do
    if logs[i]:find('CROSS') then
      assert(logs[i]:find('valid='..tostring(expect)..' '),logs[i])
      seen=seen+1
    end
  end
  assert(seen==1)
end
local duration=track.n*80
local part=math.floor(track.n*.43)
place(-part)
activate()
cross(part,1,true,duration,false)
cross(track.n,1,true,duration,true)
cross(track.n,1,false,duration,false)
cross(track.n,1,true,0,false)
cross(track.n,2,true,duration,false)
car.wheelsOutside=4
place(0)
script.update(.01)
car.wheelsOutside=0
cross(track.n,1,true,duration,true)
car.wheelsOutside=4
for i=1,10 do script.update(.04) end
car.wheelsOutside=0
-- Game verdict counts this lap. Recovery still excludes memory promotion.
cross(track.n,1,true,duration,true)
cross(track.n,1,true,duration,true)
callbacks.jump()
released()
place(-part)
activate()
cross(part,1,true,duration,false)
cross(track.n,1,true,duration,true)
callbacks.close()
released()
print('Mocked CSP partial, valid, invalid, missing time, skipped lap and restart passed')
do
  callbacks.reset()
  -- This block tests the old A lap/profile store. S has no such store.
  selectPolicy('entry')
  local db,record={},nil
  sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
  ac.getTyresName=function() return 'test' end
  ac.storage=function(layout,key)
    db[key]=db[key] or layout
    if layout.record~=nil and not key:match('^manual1:') and not key:match('^dyn042:') then record=db[key] end
    return db[key]
  end
  car.isLapValid=true
  place(-part)
  activate()
  cross(part,1,true,duration,false)
  car.wheelsOutside=2
  script.update(.04)
  car.wheelsOutside=0
  cross(track.n,1,true,duration,true)
  local saved=record.record
  assert(require('./experience').decode(saved).count==1)
  car.isLapValid=false
  script.update(.04)
  cross(track.n,1,false,duration,false)
  assert(record.record==saved)
  car.isLapValid=true
  car.wheelsOutside=4
  for i=1,10 do script.update(.04) end
  car.wheelsOutside=0
  cross(track.n,1,true,duration,true)
  assert(record.record==saved)
  local history=db['driver025:session1:'].summary
  assert(history:find('maxOut=2') and history:find('cause=invalid') and history:find('cause=recovery'))
  assert(history:find('why=invalid memory=skipped') and history:find('why=recovery memory=skipped'))
  callbacks.reset()
  ac.storage,ac.getTyresName,sim.rainWetness,sim.rainIntensity,sim.roadTemperature=nil,nil,nil,nil,nil
  print('Legal excursion remembered, invalid and recovered attempts logged separately with no memory update')
end
local resets=0
ac.isCarResetAllowed=function() return true end
ac.resetCar=function() resets=resets+1 callbacks.jump() end
place(0)
car.speedMs,car.speedKmh=0,0
for i=0,3 do car.wheels[i].load=0 end
activate()
for i=1,250 do script.update(.02) end
assert(resets==1 and controls.gas==0 and controls.brake>0)
for i=0,3 do car.wheels[i].load=2700 end
for i=1,60 do
  car.brake,car.gas=controls.brake,controls.gas
  script.update(.02)
end
assert(controls.steer~=math.huge and controls.gas>0,logs[#logs])
callbacks.close()
released()
sim.isWindowForeground=false
script.windowMain()
released()
print('Mocked single rescue, no reset loop and no background activation passed')
sim.isWindowForeground=true
car.wheelsOutside=4
-- Ignore the direct request as seen in AC. Accept only two downshift pulses.
local appDriver=require('./driver')
local original=appDriver.step
local n=0
appDriver.step=function(d,c,dt)
  c.clearance=function() return 0,8 end
  return original(d,c,dt)
end
car.gear=1
activate()
for i=1,175 do
  car.brake,car.gas=controls.brake,controls.gas
  script.update(.02)
  if controls.gearDown then
    assert(controls.requestedGearIndex==0 and controls.gas==0)
    car.gear=car.gear-1
    controls.gearDown=false
    n=n+1
  end
end
assert(n==2 and car.gear==-1 and controls.gas>0,logs[#logs])
callbacks.close()
released()
appDriver.step=original
print('Mocked reverse through sequential shifts passed')

-- Exercise the actual CSP ray adapter, including mirrored side vectors.
local vector={}
function vec3(x,y,z) return setmetatable({x=x or 0,y=y or 0,z=z or 0},vector) end
function vector.__add(a,b) return vec3(a.x+b.x,a.y+b.y,a.z+b.z) end
function vector.__mul(a,v) return vec3(a.x*v,a.y*v,a.z*v) end
for _,sign in ipairs({-1,1}) do
  local p=track.p[0]
  car.position=vec3(p.x,0,p.z)
  car.look,car.up,car.side=vec3(1,0,0),vec3(0,1,0),vec3(0,0,sign)
  car.gear=1
  local calls=0
  physics={raycastTrack=function(origin,dir,length,point,normal)
    calls=calls+1
    assert(math.abs(dir.x^2+dir.z^2-1)<1e-6)
    if dir.x==1 and origin.y<.2 then normal.y=.97 return 2.1 end
    if dir.z<0 then normal.y=.1 return 1.5 end
    return -1
  end}
  local old=#logs
  activate()
  local found=false
  for j=old+1,#logs do
    if logs[j]:find('front=3.15 rear=10.00 left=1.50 right=7.00 ground=3',1,true) then found=true end
  end
  assert(calls==15 and found,logs[#logs])
  callbacks.close()
  released()
end
print('Mocked CSP surface normals, mirrored side and probe logging passed')
do
  callbacks.reset()
  local calls=0
  ac.tryToStart=function() calls=calls+1 return true end
  car.up,car.wheelsOutside,car.isInPit,car.isInPitlane=nil,0,true,true
  car.speedMs,car.gas,car.brake,car.gear=0,0,0,0
  car.autoShift,car.autoClutch,car.gearCount,car.rpmLimiter,car.rpm=false,false,6,8000,950
  car.position,car.look={x=10,y=0,z=0},{x=1,z=0}
  ac.FolderID={CurrentTrackLayout=1027}
  ac.getFolder=function() return 'fixture' end
  sim.isInMainMenu=true
  sim.isOnlineRace=true
  script.windowMain()
  assert(calls==0)
  sim.isOnlineRace=false
  script.windowMain()
  assert(calls==1)
  script.windowHidden()
  sim.isInMainMenu=false
  script.update(.02)
  released()
  io.load=function() return nil end
  script.windowMain()
  script.update(.02)
  released()
  local raw=string.pack('<I4I4I4I4',7,120,0,0)
  for i=1,120 do raw=raw..string.pack('<ffffi4',i,0,0,i,i) end
  io.load=function(path) assert(path=='fixture/ai/pit_lane.ai') return raw end
  sim.isInMainMenu=true
  script.windowMain()
  script.update(.02)
  released()
  assert(calls==2)
  sim.isInMainMenu=false
  script.update(.02)
  script.update(.02)
  assert(controls.requestedGearIndex==1 and controls.gas==0 and controls.clutch==0,logs[#logs])
  car.gear=1
  script.update(.02)
  assert(controls.gas>0 and controls.gas<=.30 and controls.clutch>0,logs[#logs])
  car.brake=.95
  for i=1,6 do script.update(.02) end
  released()
  assert(controls.clutch==1)
  car.brake,car.gas=0,0
  script.windowMain()
  script.update(.02)
  ui.button=function(label) return label:find('Finish')~=nil end
  script.windowMain()
  script.update(.02)
  released()
  for i=1,200 do script.update(.02) end
  released()
  assert(calls==2)
  print('Mocked explicit restart, pit menu/cancel, missing route, launch, takeover and parked hold passed')
end
dofile('test_handover.lua')(car,sim,controls,callbacks,track,logs,selectPolicy)
-- Reuse one CSP app, journal and profile for two pilot activations.
-- Simulate the pit join on a segment of the fixture route. This checks
-- callbacks and sampling only, not the physics of a real pit departure.
do
  callbacks.reset()
  local saved={}
  ac.storage=function(layout,key) saved[key]=saved[key] or layout return saved[key] end
  ac.getTyresName=function() return 'M' end
  ac.CameraMode={Cockpit=1}
  sim.cameraMode,sim.rainWetness,sim.rainIntensity,sim.roadTemperature=1,0,0,34
  car.tractionControlMode,car.absMode,car.ffbMultiplier=3,1,1
  local raw=string.pack('<I4I4I4I4',7,120,0,0)
  for i=0,119 do
    local p=track.p[(i-50)%track.n]
    raw=raw..string.pack('<ffffi4',p.x,0,p.z,i*track.step,i)
  end
  io.load=function() return raw end
  selectPolicy('self')
  ui.selectable=function(s) return s=='AI 训练' end
  ui.checkbox=function() return false end
  for attempt=1,2 do
    local before=#logs
    car.isInPit,car.isInPitlane=true,true
    place(-45)
    car.speedMs,car.speedKmh,car.gas,car.brake,car.gear,car.rpm=0,0,0,0,1,1800
    car.position={x=car.position.x,z=car.position.z,y=0}
    ui.button=function(label) return label:find('Pit exit') end
    script.windowMain()
    script.update(.02)
    assert(controls.steer~=math.huge,logs[#logs])
    car.isInPit,car.isInPitlane=false,false
    for j=6,114 do
      place(j-50)
      if j==50 then car.lapCount=car.lapCount+1 end
      car.position={x=car.position.x,z=car.position.z,y=0}
      car.gas,car.brake=controls.gas,controls.brake
      script.update(.08)
    end
    ui.button=function(label) return label:find('Finish') end
    script.windowMain()
    script.update(.02)
    car.isInPit,car.isInPitlane=true,true
    car.speedMs,car.speedKmh=0,0
    script.update(.02)
    released()
    local history=table.concat(logs,'\n',before+1)
    assert(history:find('AD50 start') and history:find('Parked in pits'),history:sub(-400))
    assert(history:find('explore reason=finish windows=[1-9]'),history:sub(-550))
  end
  print('PASS 054 two S pit departures, cockpit sampling and parked releases')
end
dofile('test_recovery.lua')
