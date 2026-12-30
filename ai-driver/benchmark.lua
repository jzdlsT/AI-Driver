-- Offline validation only. No AC or CSP is running in this model.
-- Evaluate the application together with its UI callbacks, lap counter and input output.
package.path='./AIDriver/?.lua;'..package.path
local min,max,sqrt,abs,cos,sin=math.min,math.max,math.sqrt,math.abs,math.cos,math.sin
local n=#points
local function clamp(x,a,b) return max(a,min(x,b)) end
local function P(i) return points[i%n+1] end
local function sample(s) return P(math.floor(n*s+.5)) end
local function projection(x,z,idx)
  local best,err,s,margin=math.huge
  for i=idx-5,idx+5 do
    local a,b=P(i),P(i+1)
    local dx,dz=b[1]-a[1],b[2]-a[2]
    local d2=dx*dx+dz*dz
    local u=clamp(((x-a[1])*dx+(z-a[2])*dz)/d2,0,1)
    local ex,ez=x-a[1]-u*dx,z-a[2]-u*dz
    local dist=ex*ex+ez*ez
    if dist<best then
      best,s=dist,i+u
      err=(ez*dx-ex*dz)/sqrt(d2)
      margin=min(a[3]+err,a[4]-err)-(gt and 1.0 or .85)
    end
  end
  return s,margin
end
local saved={}
local function run(hz,mu,lag,steering,variant,offset,speed,angle)
  local ratios={78,116,153,194,235,282}
  local ups,downs,limiterAge,maxLimiter=0,0,0,0
  local start=P(0)
  local h=math.atan(P(1)[2]-start[2],P(1)[1]-start[1])
  local pos={x=start[1]-sin(h)*(offset or 0),z=start[2]+cos(h)*(offset or 0)}
  h=h+(angle or 0)
  local car={position=pos,look={x=cos(h),z=sin(h)},splinePosition=0,steer=0,speedMs=0,speedKmh=0,
    gear=speed and 2 or 1,autoShift=true,autoClutch=true,rpm=900,wheels={},wheelsOutside=0,acceleration={x=0,z=0},
    lapCount=0,previousLapTimeMs=0,gas=0,brake=0,physicsAvailable=true,isAIControlled=false}
  if manual then car.autoShift,car.autoClutch,car.rpmLimiter,car.gearCount=false,false,8000,6 end
  for i=0,3 do car.wheels[i]={load=2600,ndSlip=0,slipRatio=0,surfaceGrip=1} end
  local sim={isOnlineRace=false,carsCount=1,raceSessionType=4,trackLengthM=length,
    isWindowForeground=true,isLive=true,roadGrip=mu,allowedTyresOut=variant=='strict' and 0 or 2}
  car.isLapValid=true
  local controls={}
  local lastlog=''
  local valid=0
  ac={getSim=function() return sim end,getCar=function() return car end,SessionType={Hotlap=4,Practice=1},
      getCarMaxSpeedWithGear=function(_,g) return ratios[g] end,
      onRelease=function() end,onCarJumped=function() end,onSessionStart=function() end,log=function(msg)
        lastlog=msg
        if msg:find('AIDriver line ') and variant=='base' then print(msg) end
        if msg:find('valid=true') then valid=valid+1 end
      end,
      hasTrackSpline=function() return true end,
      getCarID=function() return 'abarth500' end,getTrackFullID=function() return 'mock' end,
      trackProgressToWorldCoordinate=function(s) local p=sample(s) return {x=p[1],z=p[2]} end,
      getTrackAISplineSides=function(s) local p=sample(s) return {x=p[3],y=p[4]} end,
      isControllerGasPressed=function() return false end,
      overrideCarControls=function() return controls end}
  script={}
  local function noop() end
  ui={button=function() return true end,availableSpaceX=function() return 300 end,
      checkbox=noop,textColored=noop,text=noop,separator=noop,progressBar=noop,textWrapped=noop}
  rgbm,vec2=noop,noop
  -- Synthetic high-power RWD plant on the selected local track. The assumed
  -- chassis parameters below are test inputs, not measured Ferrari data.
  local narrow=variant=='narrow-lock' or variant=='high-gain'
  if gt then
    ac.getCarID=function() return 'ferrari_599xxevo' end
    ac.getTrackFullID=function() return slug end
    car.tractionType,car.steerLock=0,360
    if narrow then
      ac.getCarID=function() return 'mclaren_mp412c_gt3' end
      car.steerLock=math.deg(.279)*13
    end
    car.aabbSize={x=2,z=4.8}
    ac.INIConfig={carData=function(_,file)
      return {get=function(_,section,key,default)
        if file=='suspensions.ini' and key=='WHEELBASE' then return narrow and 2.67 or 2.75 end
        if file=='car.ini' and key=='STEER_RATIO' then return 13 end
        return default
      end}
    end}
    if variant=='fallback' then ac.INIConfig=nil end
  end
  local finish,requests,stable=0,0,0
  local original,prior,profile
  if handoff then
    sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
    ac.getTrackFullID=function() return 'ks_vallelunga-club_circuit' end
    ac.getTyresName=function() return 'SM' end
    ac.storage=function(layout,key)
      saved[key]=saved[key] or layout
      if layout.record~=nil and key:match('^dyn043:') then
        original=saved[key].record
        profile=saved[key]
      end
      return saved[key]
    end
    local oldLog=ac.log
    ac.log=function(msg)
      oldLog(msg)
      if msg:find('memory prior=') then
        prior=tonumber(msg:match('prior=(%d+)'))
        print(msg)
      end
    end
    ac.tryToTeleportToPits=function()
      assert(car.speedMs<.05 and stable>1.4 and controls.brake>.2 and controls.gas==0)
      requests=requests+1
      if variant=='denied' then return false end
      if variant=='unconfirmed' then return true end
      car.isInPit=true
      return true
    end
  end
  if transferTrial then
    sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
    car.tractionControlMode,car.absMode=3,3
    ac.getTyresName=function() return 'M' end
    ac.storage=function(layout,key)
      trialStorage[key]=trialStorage[key] or layout
      return trialStorage[key]
    end
    local sink=ac.log
    ac.log=function(msg)
      if msg:find('transfer prior=') then
        print(slug,msg)
        matched=tonumber(msg:match('matchedNodes=(%d+)'))
      elseif msg:find('transfer votes=') then
        print(slug,msg)
      elseif msg:find('memory prior=') then
        assert(msg:find('memory prior=0 '),'local lap history leaked')
      end
      sink(msg)
    end
  end
  if trainingTest then trainingTest(ac,ui,car,sim) end
  if not dashboardTest and (handoff or transferTrial or trainingTest or compareStream) then
    local storage=ac.storage
    ac.storage=function(layout,key)
      if layout.mode then
        local pref=storage and storage(layout,key) or layout
        pref.pilot043=pref.policy or 'entry'
        return pref
      end
      if storage then return storage(layout,key) end
      return layout
    end
  end
  dofile('AIDriver/AIDriver.lua')
  if compareStream then
    local sink=ac.log
    ac.log=function(msg)
      if msg:find('AD40|ROW|',1,true) then
        captured=captured+1
        if failObserver then error('mock logger failure') end
      end
      sink(msg)
    end
  end
  script.windowMain()
  if handoff then
    assert(prior==({parked=0,denied=2,unconfirmed=4})[variant])
    ui.button=function(label) return label:find('Finish')~=nil end
  end
  local t,v,yaw,rudder,gas,brake,progress,startTime,shiftTime=0,0,0,0,0,0,0,0,0
  if speed then v=speed car.speedMs=v car.speedKmh=v*3.6 end
  local peak,lowest,prevSteer,maxRate,prevGas,prevBrake,maxGR,maxBR=0,math.huge,0,0,0,0,0,0
  local trace
  local worstS=0
  if variant=='base' then
    trace=assert(io.open('../build/ai/trace-'..slug..'.csv','w'))
    trace:write('offline_seconds,lap,progress,speed_kmh,steer,gas,brake,margin_m,lat_g,lon_g\n')
  end
  local nextPrint=0
  local fullSeconds,strongest=0,0
  local upshift={53,95,137,179}
  for k=1,hz*(trainingSeconds or 3000) do
    local dt=1/hz
    if variant=='jitter' then dt=dt*(1+.4*sin(k*.7)) end
    if finish>0 then
      if v<.05 then stable=stable+dt else stable=0 end
      if car.isInPit then
        script.update(dt)
        assert(controls.steer==math.huge and requests==1 and lastlog:find('Parked in pits'))
        print('MODEL ONLY parked in pits',t-finish)
        return true
      end
      if t-finish>22 then
        assert(variant~='parked' and requests==1 and v<.05 and controls.brake>.2 and controls.gas==0)
        print('MODEL ONLY still braking',variant)
        return true
      end
    end
    if compareStream then
      car.timestamp=t*1000
      car.localAngularVelocity={y=yaw}
      car.tractionControlInAction,car.absInAction=false,false
      car.tractionControlMode,car.absMode,car.compoundIndex=1,1,0
      for i=0,3 do
        local w=car.wheels[i]
        w.tyreLoadedRadius,w.angularSpeed,w.tyreCoreTemperature=.31,v/.31,80
      end
    end
    script.update(dt)
    if dashboardTest then dashboardTest(ui,car,sim,t) end
    if compareStream then
      compareStream:write(string.pack('<ddddiii',controls.gas,controls.brake,controls.steer,
        controls.clutch or 1,controls.gearUp and 1 or 0,controls.gearDown and 1 or 0,controls.requestedGearIndex))
    end
    if controls.steer==math.huge or not controls.steer then
      print('ABORT',variant,hz,t,progress/n,lastlog)
      if trace then trace:close() end
      return false
    end
    local rate=abs(controls.steer-prevSteer)/dt
    maxRate=max(maxRate,rate)
    maxGR=max(maxGR,abs(controls.gas-prevGas)/dt)
    maxBR=max(maxBR,abs(controls.brake-prevBrake)/dt)
    if finish>0 then assert(controls.gas==0 and not controls.gearUp and not controls.gearDown)
    else assert(maxGR<=5.01) end
    assert(rate<2.21 and controls.gas*controls.brake==0 and maxBR<=3.61)
    if car.lapCount==1 then
      if controls.gas==1 then fullSeconds=fullSeconds+dt end
      strongest=max(strongest,controls.brake)
    end
    prevSteer,prevGas,prevBrake=controls.steer,controls.gas,controls.brake
    -- Actuator delay, upshift torque cut, FWD power limit, drag and tyre force budget.
    rudder=rudder+(controls.steer-rudder)*(1-math.exp(-dt/lag))
    gas=gas+(controls.gas-gas)*(1-math.exp(-dt/.065))
    brake=brake+(controls.brake-brake)*(1-math.exp(-dt/.045))
    local speed=v*3.6
    if manual then
      assert(not (controls.gearUp and controls.gearDown))
      if controls.gearUp or controls.gearDown then
        assert(t>=shiftTime)
        if controls.gearUp then car.gear=car.gear+1 ups=ups+1
        else car.gear=car.gear-1 downs=downs+1 end
        assert(ratios[car.gear] and speed<ratios[car.gear])
        shiftTime=t+.16
      end
      car.rpm=max(900,speed/ratios[car.gear]*car.rpmLimiter)
      if car.rpm>=car.rpmLimiter then gas=0 end
      limiterAge=car.rpm>=car.rpmLimiter and controls.gas>.8 and t>=shiftTime and limiterAge+dt or 0
      maxLimiter=max(maxLimiter,limiterAge)
    elseif t>=shiftTime and car.gear<5 and speed>upshift[car.gear] then
      car.gear=car.gear+1
      shiftTime=t+.22
    elseif t>=shiftTime and car.gear>1 and speed<upshift[car.gear-1]*.76 then
      car.gear=car.gear-1
    end
    local available=gt and min(10.5,470000/(1310*max(1,v))) or min(4.5,100000/(1100*max(1,v)))
    local requested=available*gas*(t<shiftTime and 0 or 1)-brake*(variant=='high-gain' and 19 or gt and 13 or 10.8)
    local resistance=.17+.00038*v*v
    -- Optional validation plants. Never pass these coefficients to the driver.
    local force=9.5*mu
    if plant050 then
      force=force*plant050.grip+plant050.aero*v*v
      local rev=car.rpm/car.rpmLimiter
      local pull=plant050.drive*(1-plant050.fade*max(0,(rev-.77)/.23)^2)
      requested=available*pull*gas*(t<shiftTime and 0 or 1)-brake*plant050.brake
    end
    local ax=clamp(requested,-force,force*.65)
    local limit=sqrt(max(.001,force*force-ax*ax))
    local ay=v*v*math.tan(steering*rudder)/((narrow and 2.67 or gt and 2.75 or 2.30)*(1+(decay or (gt and .0003 or .00048))*v*v))
    local targetYaw=clamp(ay,-limit,limit)/max(1,v)
    yaw=yaw+(targetYaw-yaw)*(1-math.exp(-dt/.075))
    h=h+yaw*dt
    v=max(0,v+(ax-resistance)*dt)
    car.look.x,car.look.z=cos(h),sin(h)
    pos.x,pos.z=pos.x+v*dt*cos(h),pos.z+v*dt*sin(h)
    t=t+dt
    car.gas,car.brake,car.steer=gas,brake,rudder*450
    car.speedMs,car.speedKmh=v,v*3.6
    car.acceleration.x,car.acceleration.z=yaw*v/9.81,(ax-resistance)/9.81
    peak=max(peak,v*3.6)
    for i=0,3 do
      local w=car.wheels[i]
      w.load=max(150,2700+(i%2==0 and 1 or -1)*yaw*v*90+(i<2 and -1 or 1)*ax*80)
      w.ndSlip=sqrt(ay*ay+ax*ax)/force
      w.slipRatio=(gt and i<2 and ax>0) and 0 or ax/force*.09
    end
    local old=progress
    local margin
    progress,margin=projection(pos.x,pos.z,math.floor(old))
    if margin<lowest then lowest,worstS=margin,progress/n%1 end
    car.splinePosition=progress/n%1
    -- Approximate axle ends 15 cm inboard of the body. Record body
    -- overhang separately from the synthetic two-/zero-wheel policy.
    car.wheelsOutside=margin<-(2*(gt and 1 or .85)-.15) and 4 or (margin<-.15 and 2 or 0)
    if car.wheelsOutside>sim.allowedTyresOut then car.isLapValid=false end
    if trace and t>=nextPrint then
      nextPrint=t+.099
      trace:write(('%.4f,%d,%.6f,%.3f,%.5f,%.5f,%.5f,%.3f,%.4f,%.4f\n'):format(
          t,car.lapCount,car.splinePosition,v*3.6,controls.steer,controls.gas,controls.brake,margin,
          car.acceleration.x,car.acceleration.z))
    end
    if progress>=(car.lapCount+1)*n then
      local crossing=t-dt*(progress-(car.lapCount+1)*n)/max(.000001,progress-old)
      local lap=crossing-startTime
      startTime=crossing
      car.lapCount=car.lapCount+1
      car.isLastLapValid,car.isLapValid=car.isLapValid,true
      car.previousLapTimeMs=math.floor(lap*1000+.5)
      summary:write(('%s,%s,%d,%.2f,%d,%.3f,%.1f,%.3f,%.3f,%.3f,%.3f,%s,%s,%d\n'):format(
         slug,variant,hz,mu,car.lapCount,lap,peak,lowest,maxRate,maxGR,maxBR,tostring(lowest>=0),
         tostring(car.isLastLapValid),sim.allowedTyresOut))
      if not car.isLastLapValid then print('BOUNDARY',variant,car.lapCount,lowest,worstS) end
      peak,lowest,maxRate,maxGR,maxBR=0,math.huge,0,0,0
    end
    if handoff and car.lapCount>=runs and finish==0 then
      script.update(dt)
      assert(valid==runs-1 and v>20)
      assert(profile.record~=original)
      local id=saved['driver025:journal:'].serial
      local journal=saved['driver025:session'..(id%4)..':']
      assert(id==({parked=1,denied=2,unconfirmed=3})[variant])
      assert(journal.summary:find('memory=saved') and journal.summary:find('why=clean'))
      assert(journal.part1:find('peakBrake=') and journal.part1:find('condition='))
      script.windowMain()
      finish=t
    elseif not handoff and car.lapCount>=runs then
      if manual then
        print('MODEL ONLY manual up/down',ups,downs)
        if slug=='synthetic-sweeper' then
          -- A constant-radius sequence can legitimately stay in gear.
          -- Each individual shift is already checked for over-rev and overlap.
          assert(ups>0 and car.gear==1+ups-downs and maxLimiter<.5,
            'inconsistent gear count or sustained limiter')
        else assert(ups>=runs and downs>=runs,'insufficient shifts for test') end
      end
      script.update(dt)
      if trace then trace:close() end
      if variant=='base' and (slug=='ks_vallelunga-classic_circuit-gt'
        or slug=='ks_zandvoort-gt' or slug=='ks_vallelunga-club_circuit') then
        assert(fullSeconds>3 and strongest>.5,'No sustained full power or firm braking on timed lap')
      end
      print(('Offline only %s %dHz laps=%d accepted=%d'):format(variant,hz,car.lapCount,valid))
      script.windowHidden()
      return valid==runs-1
    end
  end
  if trace then trace:close() end
  return false
end
if trainingTest then
  summary={write=function() end}
  local clean=run(trainingHz or 60,trainingMu or 1,.065,trainingSteer or .52,trainingVariant or 'training')
  trainingResult=clean
  return
end
if handoff then
  summary={write=function() end}
  assert(run(60,1,.065,.52,'parked'))
  assert(run(60,1,.065,.52,'denied'))
  assert(run(60,1,.065,.52,'unconfirmed'))
  return
end
if gt then slug=slug..'-gt' end
summary=assert(io.open('../build/ai/laps-'..slug..'.csv','w'))
summary:write('track,scenario,hz,grip,lap,offline_seconds,peak_kmh,min_margin_m,max_steer_rate,max_gas_rate,max_brake_rate,inside,model_valid,allowed_out\n')
if transferTrial then
  assert(run(60,1,.065,.279,'narrow-lock'))
  summary:close()
  return
end
if gain then
  local center=(P(0)[4]-P(0)[3])*.5
  print(slug,'center offset',center)
  local pass=run(60,1,.065,gain,'measured-response')
  pass=run(60,1,.065,gain,'center-start',center) and pass
  pass=run(60,.95,.085,gain,'rolling-start',center,50/3.6,.06) and pass
  summary:close()
  assert(pass,'Steering sensitivity scenario failed')
  return
end
if gt then
  local pass=run(60,1,.065,.483,'base')
  if compareStream then
    compareStream:close()
    summary:close()
    assert(pass and (expected=='old' and captured==0 or expected=='enabled' and captured>100
      or expected=='fail' and captured==1))
    return
  end
  pass=run(30,.9,.080,.42,'lowfps') and pass
  pass=run(144,1,.055,.56,'highfps') and pass
  pass=run(60,.82,.075,.48,'fallback') and pass
  if slug=='ks_vallelunga-classic_circuit-gt' or slug=='ks_zandvoort-gt' then
    pass=run(60,1,.065,.279,'narrow-lock') and pass
  end
  if slug=='ks_zandvoort-gt' then
    pass=run(60,.98,.065,.279,'high-gain') and pass
    pass=run(60,1,.065,.483,'strict') and pass
  end
  summary:close()
  assert(pass,'GT compatibility failed')
  return
end
local pass=run(60,1,.065,.52,'base')
pass=run(30,1,.080,.48,'lowfps') and pass
pass=run(144,1,.055,.56,'highfps') and pass
pass=run(60,.82,.075,.50,'lowgrip') and pass
pass=run(60,.95,.085,.49,'jitter') and pass
summary:close()
assert(pass,'One or more offline cases failed')
