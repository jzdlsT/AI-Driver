-- Pass the actual CSP adapter callbacks from test_driver.lua.
return function(car,sim,input,callbacks,track,logs,selectPolicy)
  local H=require('./handover')
  local h=H.new()
  local idle={turn=0,gas=0,brake=0}
  h.mode='seamless'
  H.yieldCar(h,true,false)
  for i=1,150 do assert(not H.resume(h,idle,true,.02)) end
  H.resume(h,{turn=.2,gas=0,brake=0},true,.02)
  for i=1,200 do assert(not H.resume(h,idle,false,.02)) end
  for i=1,55 do assert(not H.resume(h,idle,true,.02)) end
  assert(not H.resume(h,{turn=0,gas=0,brake=.10},true,.02))
  assert(not H.resume(h,nil,true,.02) and not h.waiting)
  H.yieldCar(h,true,true)
  for i=1,62 do assert(not H.resume(h,idle,true,.02)) end
  assert(H.resume(h,idle,true,.02))
  local key,choice,click,lapOption,connected=false,nil,nil,false,true
  local axes={[0]=0,[2]=-1,[5]=-1}
  ac.KeyIndex={J=74}
  ac.isKeyDown=function(k) assert(k==74) return key end
  ac.getJoystickName=function() if connected then return 'Wheel' end end
  ac.getJoystickInstanceGUID=function() return 'test' end
  ac.getControllerSteerValue=function() return axes[0] end
  ac.getJoystickAxisValue=function(_,axis) return axes[axis] end
  ac.INIConfig={controlsConfig=function() return {get=function(_,section,k)
    if k=='INPUT_METHOD' then return 'WHEEL' end
    if k=='JOY' then return 0 end
    return ({STEER=0,THROTTLE=2,BRAKES=5})[section]
  end} end}
  ui.combo=function(_,_,fn) fn() end
  ui.selectable=function(label) return label==choice end
  ui.checkbox=function(label) return lapOption and label:find('接管时',1,true) end
  ui.button=function(label) return click and label:find(click,1,true) end
  local function panel(mode,action,finish)
    choice,click,lapOption=mode,action,finish
    script.windowMain()
    choice,click,lapOption=nil,nil,false
  end
  local function frame(dt)
    car.brake,car.gas=input.brake or 0,input.gas or 0
    script.update(dt or .02)
  end
  local function press()
    key=true frame() key=false frame()
  end
  local function released() assert(input.steer==math.huge and input.gas==0 and input.brake==0,logs[#logs]) end
  callbacks.reset()
  car.isInPit,car.isInPitlane,car.wheelsOutside=false,false,0
  car.gear,car.rpm,car.gas,car.brake=1,2000,0,0
  car.speedMs,car.speedKmh=10,36
  car.localAngularVelocity={y=0}
  local k
  for j=0,track.n-1 do
    local ok=true
    for a=0,8 do if math.abs(track.p[(j+a)%track.n].k)>.007 then ok=false end end
    if ok then k=j break end
  end
  local a,b=track.p[k],track.p[(k+1)%track.n]
  car.splinePosition,car.position=k/track.n,a
  car.look={x=(b.x-a.x)/a.ds,z=(b.z-a.z)/a.ds}
  local prior='5,0,0,0,0,0,0,0,0,0,0,0,0,157515,0.92,34,1,174078,0.955,34,1,172377,0.99,34,1,171206,1.025,34,1,170130,1.06,34,1,171206,1.025,34,1'
  local legacy={record=prior}
  sim.rainIntensity,sim.rainWetness,sim.roadTemperature=0,0,34
  ac.getTyresName=function() return 'M' end
  ac.storage=function(layout,id)
    if id:sub(1,8)=='manual1:' then return legacy end
    return layout
  end
  selectPolicy('legacy')
  panel('按键切换')
  key=true
  for i=1,15 do frame() end
  assert(input.steer~=math.huge)
  local quarantine=false
  for _,msg in ipairs(logs) do if msg:find('quarantine stuck gear') then quarantine=true end end
  assert(quarantine and legacy.record==prior)
  key=false frame() press() released()
  sim.isPaused=true press() released() sim.isPaused=false
  selectPolicy('entry')
  panel('无感交接','Drive')
  frame()
  assert(input.steer~=math.huge,logs[#logs])
  axes[0]=.28
  for i=1,6 do frame() end
  released()
  axes[0]=0
  car.localAngularVelocity.y=.2
  for i=1,100 do frame() end
  released()
  car.localAngularVelocity.y=0
  for i=1,64 do frame() end
  assert(input.steer~=math.huge,logs[#logs])
  axes[5]=-.5 frame() released()
  connected=false frame() connected=true axes[5]=-1
  for i=1,100 do frame() end
  released()
  panel('AI 训练','Drive',true)
  frame()
  panel(nil,'跑完本圈收车')
  frame()
  assert(input.gas>0)
  car.lapCount=car.lapCount+1
  car.isLastLapValid=false
  car.previousLapTimeMs=120000
  frame()
  assert(input.gas==0)
  for i=1,15 do frame() end
  assert(input.brake>0 and input.steer~=math.huge)
  panel(nil,'Manual now') released()
  frame()
  panel('AI 训练','Drive',true)
  frame() press()
  for i=1,16 do frame() end
  assert(input.gas==0 and input.brake>0)
  panel(nil,'Manual now') released()
  frame()
  for _,bad in ipairs({'','-1','10.2','1000','foo'}) do
    ui.inputText=function() return bad end
    panel('AI 训练','Drive')
    frame()
    released()
  end
  ui.inputText=function() return '2' end
  selectPolicy('rollout')
  panel('AI 训练','Drive')
  for j=1,3 do
    car.lapCount=car.lapCount+1
    car.isLastLapValid=false
    frame()
    if j<3 then
      for m=1,5 do frame() end
      assert(input.gas>0,logs[#logs])
    end
  end
  assert(input.gas==0 and not input.gearUp)
  for j=1,6 do frame() end
  assert(input.brake>0 and input.gas==0)
  local reached=false
  for _,msg in ipairs(logs) do if msg:find('training attempt=2 goal=2') then reached=true end end
  assert(reached)
  panel(nil,'Manual now') released()
  frame()
  ui.inputText=nil
  selectPolicy('entry')
  panel('按键切换','Drive')
  car.rpm=7800
  for i=1,150 do frame(.002) if input.gearUp then break end end
  assert(input.gearUp)
  frame(.002)
  assert(input.gearUp,'cleared before physics update')
  input.gearUp=false
  frame(.002)
  assert(not input.gearUp,'reasserted consumed shift')
  car.gear=2 car.rpm=5100 frame(.002)
  assert(not input.gearUp)
  script.windowHidden()
  press() released()
  print('Actual panel modes, held key, device loss, automatic return, training finishes and high-FPS shifts passed')
end
