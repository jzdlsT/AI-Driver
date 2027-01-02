-- Offline single-car CSP application. Optional wear fixture is isolated from driving.
local D=require('./driver')
local LapClock=require('./lap_clock')
local Sectors=require('./sectors')
local sectors
local station={tab=1}
local Pedals=require('./pedal_trace')
local history=Pedals.new()
local PedalSearch=require('./pedal_search')
local S=require('./speed_plan')
local M=require('./experience')
local G=require('./gearbox')
local P=require('./pit_exit')
local H=require('./handover')
local Controls=require('./controls')
local Transfer=require('./transfer')
local Dynamics=require('./dynamics')
local Search=require('./pace_search')
local Dash=require('./dashboard')
local Tyres=require('./tyre_state')
local Budget=require('./axle_budget')
local Trace=require('./action_trace')
local Trials=require('./trials')
local LocalMemory=require('./practice_memory')
local Corner=require('./corner_response')
local Approach=require('./approach')
local Archive=require('./stint_log')
local Capability=require('./capability')
local archive
local function diagnostic(fn,...)
  if archive and not pcall(fn,archive,...) then archive=nil end
end
local Bench=require('./benchmark')
local Protocol,W,T=require('./protocol'),require('./wear_lab'),require('./telemetry')
local recorder,lockWear=nil,false
local Q=require('./test_queue')
local selection,queue=Q.standard(),nil
local shadowEnabled=true
local bench,benchDB=nil,Bench.open(ac.storage)
local past,pastIndex=Bench.history(benchDB),1
local function learningStorage(layout,k)
  if bench then return layout end
  return ac.storage(layout,k)
end
local trialSamples=0
local function trialLog(s)
  if s:sub(1,2)~='F ' then T.note(recorder,'AD50 '..s) end
  -- Limit only the text mirror. Scoring uses all samples in Trials.frame.
  if s:sub(1,2)=='F ' then
    trialSamples=trialSamples+1
    if trialSamples>11000 or trialSamples%5~=1 then return end
  elseif s:match('^health ') then
    ac.log(('AD50 mirror samples=%d logged=%d stride=5'):format(trialSamples,math.min(2200,math.ceil(trialSamples/5))))
  end
  if bench then Bench.note(bench,s) end
  diagnostic(Archive.note,s)
  ac.log('AD50 '..s)
end
local function experiment(d,fn,...)
  if not d.trials or d.trials.disabled then return end
  local ok,why=pcall(fn,d.trials,...)
  if not ok then
    d.probe,d.trials=nil,nil
    trialLog('disabled '..tostring(why))
  end
end
local freeze=false
local slot=1
local hand=H.new()
local visible=false
local device
local preferences
local goal,policy,rebind=0,'self',false
local policies={self='S 自主标定 · 工程',entry='A 动态入弯 · 对照',rollout='B 轨迹推演 · 对照',legacy='P1 对照'}
local function lapGoal(n) return math.floor(math.max(0,math.min(999,tonumber(n) or 0))+.5) end
if ac.storage then
  local ok,p=pcall(ac.storage,{mode='key',finishLap=false,goal=0,policy='entry',pilot043='self',slot043=1},'driver040p1:preferences:')
  if ok and p and (p.mode=='key' or p.mode=='seamless' or p.mode=='training') then
    preferences,hand.mode,hand.finishLap=p,p.mode,p.finishLap
    goal,policy=lapGoal(p.goal),'self'
    slot=math.floor(math.max(1,math.min(9,tonumber(p.slot043) or 1)))
  end
end
local goalText,goalError,editing=tostring(goal),false,false
local function persist()
  if bench then return end
  if preferences then preferences.mode,preferences.finishLap=hand.mode,hand.finishLap end
  if preferences then preferences.goal,preferences.pilot043,preferences.slot043=goal,policy,slot end
end
local function physical()
  if not device then return nil end
  local ok,p=pcall(Controls.read,device)
  if ok and p then return p end
  device=nil
  return nil
end
local loaded,Observer=pcall(require,'./observer')
local observe=loaded
local shadow
local pending
local sim,car=ac.getSim(),ac.getCar(0)
local input,state,track=nil,nil,nil
local status='手动  /  Manual'
local best,last,valid=0,0,0
local pace=.92
local memory,store,profile,lapRisk
-- Diagnostics survive CSP log rotation. Four sessions, each with 16 chunks
-- of 32 events plus a separate short history of crossings and handovers.
-- Failure to open or save this optional journal never interrupts control.
local journal
local function openJournal()
  if not ac.storage then return end
  local counter=ac.storage({serial=0},'driver025:journal:')
  local number=counter.serial+1
  local layout={id=0,events=0,summary=''}
  for i=1,16 do layout['part'..i]='' end
  local slot=ac.storage(layout,'driver025:session'..(number%4)..':')
  slot.id,slot.events,slot.summary=number,0,''
  counter.serial=number
  journal=slot
end
local function appendEvent(msg)
  local n=journal.events
  local field='part'..(1+math.floor(n/32)%16)
  local row=('%d.%d %.2f %s\n'):format(journal.id,n,state and state.time or 0,msg)
  journal[field]=(n%32==0 and '' or journal[field])..row
  journal.events=n+1
  -- Keep summaries useful even after hundreds of shifts in a long session.
  if not msg:match('^RUN ') and not msg:match('^shift request') and not msg:match('^brake start') then
    journal.summary=(journal.summary..row):sub(-12000)
  end
end
local function record(msg)
  T.note(recorder,msg)
  diagnostic(Archive.note,msg)
  if journal and not pcall(appendEvent,msg) then
    journal=nil
    ac.log('AIDriver journal unavailable')
  end
end
local function event(msg)
  record(msg)
  ac.log('AIDriver '..msg)
end
-- Only the adapter reads CSP fields. Keep the known Abarth calibration.
local function within(v,lo,hi,default)
  return type(v)=='number' and v>=lo and v<=hi and v or default
end
local function carSetting(file,group,item)
  if not ac.INIConfig then return nil end
  local ok,value=pcall(function() return ac.INIConfig.carData(0,file):get(group,item,0) end)
  if ok then return value end
end
local function vehicle(id)
  local original=id=='abarth500'
  local drive=car.tractionType
  local cfg={drive=drive==0 and 'RWD' or drive==1 and 'FWD'
    or (drive==2 or drive==3) and 'AWD' or (original and 'FWD' or 'ALL')}
  local gears=within(car.gearCount,1,12,nil)
  local rpm=within(car.rpmLimiter,1500,22000,nil)
  local radius=within(car.wheels[cfg.drive=='FWD' and 0 or 2].tyreRadius,.16,.55,nil)
  if gears and rpm and radius then
    local ratio=within(carSetting('drivetrain.ini','GEARS','GEAR_'..math.floor(gears)),.2,4,nil)
    local final=within(carSetting('drivetrain.ini','GEARS','FINAL'),1,9,nil)
    if ratio and final then cfg.top=within(2*math.pi*radius*rpm/(60*ratio*final),25,145,nil) end
  end
  cfg.braking=original and 10 or 10.6
  cfg.adaptiveLaunch=policy=='self'
  cfg.lateral=original and 6.2 or 6.6
  local allowed=within(sim.allowedTyresOut,-1,4,nil)
  cfg.edgeReserve=allowed==0 and 1.4 or (allowed and (allowed<0 or allowed>=2)) and .45 or .95
  if original then
    cfg.halfWidth,cfg.specificPower=.85,90
    cfg.wheelbase,cfg.lock,cfg.thrust,cfg.launch,cfg.understeer=2.30,.52,3.6,.54,.00055
    return cfg
  end
  local base=within(carSetting('suspensions.ini','BASIC','WHEELBASE'),1.2,4.5,nil)
  if not base then
    local f,r=car.wheels[0].position,car.wheels[2].position
    if f and r then base=within(math.sqrt((f.x-r.x)^2+(f.y-r.y)^2+(f.z-r.z)^2),1.2,4.5,nil) end
  end
  local ratio=within(carSetting('car.ini','CONTROLS','STEER_RATIO'),4,40,nil)
  local lock=within(car.steerLock,80,1080,nil)
  cfg.wheelbase=base or 2.65
  cfg.lock=within(ratio and lock and math.rad(lock/ratio),.19,.88,.50)
  cfg.thrust,cfg.launch,cfg.understeer=6.5,.33,.00032
  local size=car.aabbSize
  cfg.halfLength=within(size and size.z,2,7,4.8)*.5+.1
  cfg.halfWidth=within(size and size.x,1,3,2)*.5
  return cfg
end
local function wet()
  if type(sim.rainWetness)~='number' or type(sim.rainIntensity)~='number' then return nil end
  return math.max(sim.rainWetness,sim.rainIntensity,sim.rainWater or 0)>.02
end
local function labKey()
  return Dash.profile(ac.getCarID(0),ac.getTrackFullID('-'),ac.getTyresName and ac.getTyresName(0,-1),
    wet(),car.autoShift,car.tractionControlMode,car.absMode,slot)
end
local function key()
  if policy=='self' then return labKey() end
  local k=M.key(ac.getCarID(0),ac.getTrackFullID('-'),track.length,
    ac.getTyresName and ac.getTyresName(0,-1),wet())
  local prefix=policy=='legacy' and '' or 'dyn043:'..policy..':'..tostring(car.tractionControlMode)..':'..tostring(car.absMode)..':'
  return k and prefix..(car.autoShift and 'line1:' or 'manual2:')..track.line.id..':'..k
end
local function transferKey()
  if policy=='legacy' or not ac.getTyresName then return end
  return Transfer.key(track.carID,ac.getTyresName(0,-1),wet(),not car.autoShift,
    car.tractionControlMode,car.absMode,'042-'..policy)
end
local function readTransfer()
  local k=transferKey()
  if not k then return end
  track.bankStore=ac.storage({evidence=''},k)
  track.bank=Transfer.decode(track.bankStore.evidence)
  track.bankKey=k
  event(('transfer prior=%d matchedNodes=%d'):format(#track.bankStore.evidence,Dynamics.refresh(track)))
end
local function writeTransfer()
  if not track.bank or state.mixed or track.bankKey~=transferKey() then return end
  -- Isolate the active trial from evidence that it just generated.
  local sink=track.bank
  if track.search then sink=Transfer.decode(track.bankStore.evidence) end
  local n=Transfer.merge(sink,state.evidence)
  if n>0 then
    track.bankStore.evidence=Transfer.encode(sink)
    if track.search then event(('transfer votes=%d deferred'):format(n))
    else event(('transfer votes=%d matchedNodes=%d'):format(n,Dynamics.refresh(track))) end
  end
end
local function recall()
  profile=key()
  if not profile then return end
  store=ac.storage({record=''},profile)
  memory=M.decode(store.record,policy~='legacy')
  if not memory and profile:sub(1,7)=='dyn043:' then
    local previous=ac.storage({record=''},'dyn042:'..profile:sub(8))
    memory=M.decode(previous.record)
  end
  if not memory and profile:sub(1,8)=='manual2:' then
    local old=ac.storage({record=''},'manual1:'..profile:sub(9))
    local legacy=M.decode(old.record)
    if legacy then
      -- Quarantine the recorded failed run by its four exact ACT lap times,
      -- never by car, circuit, or an arbitrary slow-lap cutoff.
      local times={}
      for _,lap in ipairs(legacy.laps) do times[lap.ms]=true end
      if times[174078] and times[172377] and times[171206] and times[170130] then
        event('quarantine stuck gear run 20261220-135305')
      else memory=legacy end
    end
  end
  memory=memory or M.new()
  if hand.mode=='training' and policy~='legacy' then
    local source
    pace,source=Search.initial(memory,sim.roadTemperature,sim.roadGrip,wet())
    event(('training seed=%.5f source=%s'):format(pace,source))
  else
    pace=M.initial(memory,sim.roadTemperature,sim.roadGrip)
    if policy~='legacy' then pace=Dynamics.warm(memory,sim.roadTemperature,sim.roadGrip,pace) end
  end
  -- Keep peaks for diagnostics. Only legacy replay treats them as
  -- permanent caution. A/B use confirmed incidents for local feedback.
  track.caution=policy=='legacy' and memory.risk or nil
end
local function saveLap(used)
  if memory and profile==key() and M.learn(memory,lapRisk,used,sim.roadTemperature,sim.roadGrip,true,car.previousLapTimeMs,policy~='legacy') then
    store.record=M.encode(memory)
    event(('memory saved samples=%d used=%.3f'):format(memory.count,used))
    return true
  end
end
local rescueEnabled=true
local function log(msg) record(msg) ac.log('AIDriver | '..msg) end
local function traceLog(msg) T.note(recorder,'AD45 '..msg) ac.log('AD45 '..msg) end
local function cancelQueue(why)
  if not queue then return end
  queue=nil
  status=why or '队列已取消'
  ac.log('AD queue '..status)
end
local function restoreMode(reason)
  if not bench then return end
  local b=bench
  bench=nil
  hand.mode,hand.finishLap,freeze,goal=b.mode,b.after,b.freeze,b.goal
  local ok=pcall(Bench.close,b,reason)
  if not ok then ac.log('ADBench close failed') end
  if b.log then
    past,pastIndex=Bench.history(benchDB),1
    station.previous=sectors
    best,last,valid,sectors,history=0,0,0,nil,Pedals.new()
  end
end
local function release(reason)
  local lastBrake=state and state.parkingBrake or input and input.brake or 0
  H.clear(hand)
  pending=nil
  if input then
    input.clutch=1
    input.gas=0
    input.brake=0
    input.steer=math.huge
    input.requestedGearIndex=0
    input.gearUp=false
    input.gearDown=false
    input=nil
  end
  if state then experiment(state,Trials.abort,state.finishing and 'finish' or 'takeover') end
  if state and state.trace then pcall(Trace.flush,state.trace,traceLog) end
  -- Only completed, reviewed passes may reach the persistent driver models.
  if state and state.t.dash and not state.t.freeze and not state.tyres then pcall(Dash.save,state.t.dash) end
  status=reason
  if shadow then pcall(Observer.close,shadow,reason) shadow=nil end
  log(reason)
  diagnostic(Archive.flush,reason)
  archive=nil
  local completed=bench
  restoreMode(reason)
  T.close(recorder,reason,completed and completed.rows)
  state=nil
  if queue then
    if reason~='Parked in pits' then cancelQueue(reason) return end
    local archived=recorder and recorder.closed and not recorder.failed and completed
      and completed.rows and benchDB.rows==completed.rows and benchDB.state=='完成'
      and past[1] and past[1].id==completed.id and past[1].rows==completed.rows
    local why=Q.park(queue,completed,archived,lastBrake,car.position)
    if why then cancelQueue(why) else status='已回房 · 等待续测' end
  end
end
local function yieldCar(reason,intent)
  local allowed=state and not (state.finishing or state.pit or state.recovery or state.resetWait)
    and sim.isWindowForeground and device~=nil
  release(reason)
  H.yieldCar(hand,allowed,intent)
end
ac.onRelease(function() if input then release('Closed') else T.close(recorder,'Closed') end end)
ac.onCarJumped(0,function()
  H.clear(hand)
  if pending and pending.brakeWait then release('Car reset') return end
  if not input then return end
  if state.pitRequest then return end
  if state.resetWait then state.resetSeen=true else release('Car reset') end
end)
ac.onSessionStart(function()
  cancelQueue('场次已切换')
  H.clear(hand)
  device=nil
  trialSamples=0
  if loaded and Observer.resetBudget then Observer.resetBudget() end
  pending=nil
  if input then release('Session reset') end
  T.close(recorder,'Session reset')
  recorder,lockWear=nil,false
  best,last,valid,pace,track=0,0,0,.92,nil
  sectors=nil
  station={tab=1}
  journal=nil
  memory,store,profile=nil,nil,nil
end)
local function closeMain()
  visible=false
  cancelQueue()
  H.clear(hand)
  if input or pending then release('手动  /  Hidden') end
end

local function guard()
  if sim.isOnlineRace or sim.carsCount~=1 or sim.isReplayActive then return 'Offline solo only' end
  if sim.raceSessionType~=ac.SessionType.Hotlap and sim.raceSessionType~=ac.SessionType.Practice then
    return 'Select Hotlap or Practice'
  end
  if not ac.hasTrackSpline() then return 'Missing AI route / fast_lane.ai' end
  if not (sim.trackLengthM>400 and sim.trackLengthM<30000) then return 'Track length outside 0.4-30 km' end
  if sim.isSessionFinished then return 'Session finished' end
end
local function available(fromPit)
  local reason=guard()
  if reason then return reason end
  if sim.isPaused or sim.isInMainMenu or not sim.isLive then return 'Enter cockpit' end
  if not car.physicsAvailable or car.isAIControlled or car.isRetired then return 'No player physics' end
  if (car.isInPit or car.isInPitlane) and not (fromPit or state and (state.finishing or state.pit)) then return 'Pit lane' end
  return nil
end

local function initLearners(d,id)
  d.corner=Corner.new(track.length,trialLog)
  if not id or hand.mode~='training' then return end
  id=id..':'..tostring(track.line.id)
  local ok,storage=pcall(learningStorage,{hints='',cursor=0},'trial062:'..id)
  d.trials=Trials.new(track.length,id,trialLog,ok and storage or nil)
  d.trials.corner=d.corner
  local opened,book=pcall(learningStorage,{groups=''},'group068:'..id)
  Trials.enablePractice(d.trials,track,opened and book or nil)
  -- Candidate stays opt-in until the matched fixed-line gates pass.
  d.trials.practice.adaptive=bench~=nil and bench.spec.candidate==true
  if bench then bench.explore=d.trials.practice end
  trialLog(('start context=%s session=%s'):format(id,journal and journal.id or '-'))
end

local function switchGrip(d,prior)
  local mode=d.tyres.mode
  local b=track.dash
  Dash.interrupt(b,'grip')
  d.gripBanks[prior]={dash=b,corner=d.corner,trials=d.trials}
  local cached=d.gripBanks[mode]
  if cached then
    track.dash,d.corner,d.trials=cached.dash,cached.corner,cached.trials
    d.gripBanks[mode]=nil
  else
    local key=profile and ('low070:'..profile)
    track.dash=Dash.open(key,learningStorage,car.ffbMultiplier)
    d.trials=nil
    initLearners(d,key)
  end
  if d.corner then d.corner.history={} end
  d.capRound,d.probe,d.practice,d.routeModel,d.pressureWindow,d.responseError=nil,nil,nil,nil,nil,nil
  Budget.clear(d.axles)
  track.vehicle.envelope=Capability.build(track.dash,track.vehicle,within(car.gearCount,1,12,6))
  Dash.checkpoint(track.dash)
  event(('grip-bank from=%s to=%s prior=%d'):format(prior,mode,track.dash.model.n))
end

local function gripCross(d,clean,attempt)
  local t=d.tyres
  if not t then return end
  local prior=t.mode
  local changed,review,usable=Tyres.cross(t,clean)
  d.gripReview=changed or review or t.mode~='base'
  local q=t.stats
  local a=q.peak
  event(('grip lap=%d mode=%s review=%d evidence=%d/%d confidence=%.2f suggest=%d flips=%d/%d reopen=%d brakeMAE=%s n=%d'):format(
    car.lapCount,t.mode,review and 1 or 0,t.votes,t.matched,t.confidence,t.suggest and 1 or 0,
    q.flips,q.brakes,q.softened,q.err and ('%.2f'):format(q.err) or '-',q.n))
  event(('authority lap=%d seconds=%.3f frontLower=%.3f rearLower=%.3f ffbSoft=%.3f gasTime=%.3f gasArea=%.5f brakeTime=%.3f brakeArea=%.5f reopenTime=%.3f'):format(
    car.lapCount,q.audited,q.front,q.rear,q.soft,q.gTime,q.gArea,q.bTime,q.bArea,q.reopenTime))
  if q.adjusted>0 or q.trimmed>0 then event(('axle lap=%d correctionFrames=%d releaseFrames=%d'):format(
    car.lapCount,q.adjusted,q.trimmed)) end
  if a then event(('pedal lap=%d k=%d request=%.3f/%.3f output=%.3f/%.3f cause=%s'):format(
    car.lapCount,a.k,a.g,a.b,a.x,a.y,a.reason)) end
  if bench and attempt then Bench.grip(bench,t) end
  if review or changed then
    experiment(d,Trials.abort,'grip-change')
    Dash.undo(track.dash)
    if changed then switchGrip(d,prior) end
    d.probe,d.practice,d.routeModel=nil,nil,nil
  elseif usable or not attempt and not d.mixed and not d.hadRescue and not d.dirty then
    Dash.checkpoint(track.dash)
  else
    Dash.undo(track.dash)
  end
end

local function continuation(q,index)
  return q and q==queue and Q.continuing(q) and q.phase=='run' and q.items[q.pos]==index
    and visible and sim.raceSessionType==ac.SessionType.Practice and not sim.isPaused
    and car.isInPit and car.speedMs>=0 and car.speedMs<.05
end

local function start(fromPit,resuming,q)
  local reason=available(fromPit)
  if reason then status=reason return end
  if not sim.isWindowForeground and not (q and continuation(q,q.items[q.pos])
      and bench and bench.spec==Protocol.modes[q.items[q.pos]]) then
    status='Start from cockpit' return
  end
  if car.gas>.1 or car.brake>.1 then
    status=car.brake>.1 and ('刹车 %.0f%%'):format(car.brake*100) or '请松油门'
    if hand.mode=='seamless' then log('seamless '..status) end
    return
  end
  if hand.mode=='seamless' and not resuming then
    device=nil
    local ok,p,why=pcall(Controls.calibrate,car)
    device=ok and p or nil
    if not device then
      status=ok and why or '无法校准轴'
      log('seamless '..status)
      return
    end
  elseif hand.mode~='seamless' then device=nil end
  H.clear(hand)
  if not car.autoShift and (not within(car.gearCount,1,12,nil) or not within(car.rpmLimiter,1000,24000,nil)) then
    status='缺少挡位数据 / Check gearbox'
    return
  end
  local pit
  if car.isInPit or car.isInPitlane then
    if car.speedMs>.5 or car.gear<0 then status='停车并挂空挡 / Stop first' return end
    local ok,result=pcall(function()
      local route=P.decode(io.load(ac.getFolder(ac.FolderID.CurrentTrackLayout)..'/ai/pit_lane.ai'))
      return P.begin(route,{x=car.position.x,y=car.position.y,z=car.position.z,fx=car.look.x,fz=car.look.z})
    end)
    if not ok or not result then
      status='请手动驶出 / Pit route unavailable'
      log(ok and 'Pit alignment unavailable' or tostring(result))
      return
    end
    pit=result
  end
  local carID,layout=ac.getCarID(0),ac.getTrackFullID('-')
  local condition=('%s g%.3f t%.1f fuel%.1f %s'):format(tostring(sim.raceSessionType),
      sim.roadGrip or -1,sim.roadTemperature or -1,car.fuel or -1,pit and 'pit' or 'track')
  if bench then
    local ready,why=Protocol.open(bench,bench.spec,ac.storage,labKey(),condition,bench.wear,car.ffbMultiplier)
    if not ready then status=why return end
    if queue then
      local err=Q.condition(queue,labKey(),bench.condition,car.ffbMultiplier,bench)
      if err then status=err return end
      if queue.pos==1 and not bench.spec.paired and bench.spec.id~='A' then
        for _,i in ipairs(queue.items) do
          if Protocol.modes[i].paired then
            local ok,msg=Protocol.open({},Protocol.modes[i],ac.storage,labKey(),condition,bench.wear,car.ffbMultiplier)
            if not ok then status=msg return end
            break
          end
        end
      end
    end
  end
  if bench then journal=nil end
  if not journal and not pcall(openJournal) then ac.log('AIDriver journal open failed') end
  local fixed=freeze and hand.mode=='training' and policy~='legacy'
  if not track or policy=='self' or hand.mode=='training' or track.search or track.freeze or track.policy~=policy or (track.bankKey and track.bankKey~=transferKey()) or track.carID~=carID or track.layout~=layout or
    math.abs(track.length-sim.trackLengthM)>.5 or profile~=key() then
    local cfg=vehicle(carID)
    local dash
    if policy=='self' then
      dash=Dash.open(labKey(),learningStorage,car.ffbMultiplier)
      if bench then
        Protocol.load(bench,dash)
        cfg.referenceOnly=bench.spec.reference
      end
      cfg.envelope=Capability.build(dash,cfg,within(car.gearCount,1,12,6))
      cfg.knownEdges=type(sim.allowedTyresOut)=='number' and sim.allowedTyresOut>=0
    end
    track=D.build(sim.trackLengthM,function(s)
      local p=ac.trackProgressToWorldCoordinate(s)
      local side=ac.getTrackAISplineSides(s)
      return p.x,p.z,side and side.x or 0,side and side.y or 0,p.y
    end,cfg)
    track.carID,track.layout,track.policy=carID,layout,policy
    best,last,valid=0,0,0
    pace,memory,store,profile=.92,nil,nil,nil
    if policy=='self' then
      profile=labKey()
      track.dash=dash
      pace=nil
    elseif not pcall(recall) then
      pace,memory,store,profile=.92,nil,nil,nil
      event('memory read failed')
    end
  end
  if memory and not pcall(readTransfer) then
    track.bank,track.bankStore,track.bankKey=nil,nil,nil
    event('transfer unavailable')
  end
  lapRisk={}
  local recovered
  if bench and bench.spec.recall then
    local err
    recovered,err=Protocol.recover(bench,track,trialLog)
    if not recovered then status=err return end
  end
  track.freeze=fixed
  if hand.mode=='training' and policy~='legacy' and policy~='self' and not fixed then track.search=Search.new(pace) end
  if policy~='legacy' and policy~='self' then track.vehicle.box=track.vehicle.box or {power={},down={}} end
  state=D.new(track,pace)
  T.close(recorder,'handover')
  recorder=T.begin(carID,layout,'version='..Bench.version..'\nmode='..(bench and bench.spec.id or hand.mode)
    ..(bench and ('\nstart_ac_lap='..tostring(car.lapCount)) or '')
    ..(queue and ('\nqueue='..Q.summary(queue.items).order..'\nposition='..queue.pos) or '')
    ..(bench and ('\nshadow='..tostring(bench.shadow~=nil)..'\nexplorer='..(bench.spec.fixed and 'frozen' or bench.spec.candidate and 'linked077' or 'legacy')) or '')
    ..'\nprofile='..(profile or '-')..'\nconditions='..(bench and bench.condition or condition)
    ..'\nwear='..tostring(sim.tyreConsumptionRate)..'\nfreeze='..tostring(fixed),track)
  station.previous=nil
  sectors=Sectors.new(layout)
  history=Pedals.new()
  if track.dash then
    local ok,obj=pcall(Archive.open,ac.storage,journal and journal.id,
      table.concat({carID,layout,profile or '-',hand.mode,fixed and 'fixed' or 'live'},' '))
    archive=ok and obj or nil
  end
  if track.dash then state.trace=Trace.new(ac.storage,journal and journal.id) end
  if track.dash then
    state.axles=Budget.new()
    if recovered then
      state.recalled,state.corner=recovered,Corner.new(track.length,trialLog)
      event(('local memory seed=%s cells=%d frozen'):format(bench.seed,bench.restored))
    elseif fixed and bench then
      -- Match transient safety feedback in the frozen controls and R.
      state.corner=Corner.new(track.length,trialLog)
    elseif not fixed then
      initLearners(state,profile)
      if state.trials and bench and bench.spec.id=='A' then
        bench.practice=state.trials.practice
      elseif state.trials and not bench and not resuming and sim.raceSessionType==ac.SessionType.Practice then
        local bucket=profile..':'..condition..':wear'..tostring(sim.tyreConsumptionRate)
          ..(':ffb%.5f'):format(car.ffbMultiplier or 0)
        local ok,store,n=pcall(LocalMemory.open,state.trials.practice,ac.storage,bucket)
        if ok then
          state.practiceStore=store
          event('engineering local memory cells='..tostring(n))
        else event('local memory unavailable') end
      end
      state.tyres,state.gripBanks=Tyres.new(),{}
      Dash.checkpoint(track.dash)
    end
  end
  state.goal,state.attempts,state.validStart=hand.mode=='training' and goal or 0,0,valid
  event(('policy=%s trainingGoal=%d'):format(policy,state.goal))
  event('adaptation '..(fixed and 'frozen' or track.dash and 'dashboard' or track.search and 'search' or 'standard'))
  state.resumeTime=resuming and 0 or nil
  if observe then
    local ok,o=pcall(function()
      return Observer.new(track,ac.getTyresName and ac.getTyresName(0,-1),state.goal)
    end)
    if ok then shadow=o else ac.log('AD40 init failed '..tostring(o)) end
  end
  state.pit,state.dirty=pit,pit~=nil
  state.gears={}
  if ac.getCarMaxSpeedWithGear then
    for i=1,within(car.gearCount,1,12,0) do state.gears[i]=ac.getCarMaxSpeedWithGear(0,i) end
  end
  state.wetStart,state.gripStart,state.condition=wet(),sim.roadGrip,1
  state.lap=car.lapCount
  state.gameValid=car.isLapValid
  state.lastCross=nil
  state.awaitStart=sim.raceSessionType==ac.SessionType.Hotlap and state.lap==0 and not pit and not resuming
  state.nextLog=0
  state.peakLat=0
  state.throttleOverride=0
  state.brakeOverride=0
  state.failTime=0
  state.hasGas=false
  state.shiftAt=.45
  state.foreground=sim.isWindowForeground
  input=ac.overrideCarControls(0)
  assert(input,'No control interface')
  status=state.foreground and '驾驶中  /  Active' or '后台驾驶  /  Background'
  log(('Start %s %s length=%.2f lap=%d'):format(ac.getCarID(0),ac.getTrackFullID('-'),track.length,state.lap))
  if bench then
    Bench.prepare(bench,benchDB,ac.storage,profile,condition,pit~=nil,function(s)
      T.note(recorder,'ADBench '..s)
      ac.log('ADBench '..s)
    end)
  end
  event('authority '..hand.mode..(resuming and ' resume' or ' explicit')..' finishLap='..tostring(hand.finishLap))
  if track.dash then
    event(('dashboard prior=%d profile=%s persistent=%s'):format(track.dash.model.n,profile or 'session',tostring(track.dash.store~=nil)))
  else
    event(('memory prior=%d pace=%.4f profile=%s'):format(memory and memory.count or 0,pace,profile or 'unavailable'))
  end
  local cfg=track.vehicle
  local line=track.line
  event(('limits allowed=%s reserve=%.2f line=%s'):format(tostring(sim.allowedTyresOut),cfg.edgeReserve,line.id))
  event(('straight links=%d'):format(track.line.links or 0))
  event(('line candidates=%d tension=%.2f estimate=%.2f meanOffset=%.2f maxOffset=%.2f clearance=%.2f'):format(
    line.candidates,line.weight,line.time,line.mean,line.peak,line.margin))
  event(('vehicle drive=%s wheelbase=%.3f lockRad=%.3f gearingKmh=%.1f'):format(cfg.drive,cfg.wheelbase,cfg.lock,(cfg.top or 0)*3.6))
  ac.log(('AIDriver assists shift=%s clutch=%s gear=%d'):format(tostring(car.autoShift),tostring(car.autoClutch),car.gear))
  event(('electronics TC=%s/%s ABS=%s/%s pit=%s'):format(tostring(car.tractionControlMode),
    tostring(car.tractionControlModes),tostring(car.absMode),tostring(car.absModes),tostring(pit~=nil)))
end

-- Briefly wait for a stationary brake hold to clear after explicit activation.
-- Never take a depressed pedal as neutral or override a held brake.
local function beginDrive()
  if hand.mode=='seamless' and sim.isWindowForeground and not available(true)
      and car.speedMs<.25 and car.gear>=0 and car.gas<=.04 and car.brake>.04 then
    pending={age=0,brakeWait=true,quiet=0,layout=ac.getTrackFullID('-'),id=ac.getCarID(0),kind=sim.raceSessionType}
    status='等待松刹车'
    log(('seamless waiting brake=%.3f'):format(car.brake))
    return
  end
  start(true)
end
-- The offline engineering driver uses the same instruments in the
-- cockpit and CSP's regular driving views. DriverSense stays cockpit-only.
local function drivingView()
  local modes=ac.CameraMode
  if not modes then return true end  -- Legacy hosts without camera metadata.
  local mode=sim.cameraMode
  return mode~=nil and (mode==modes.Cockpit or mode==modes.Drivable)
    and (sim.focusedCar==nil or sim.focusedCar==0)
end

local function testBlock(continuing)
  if not sim.isWindowForeground and not continuing then return '先点游戏窗口' end
  if not drivingView() then return '请切驾驶视角' end
end

local function runBenchmark(index,lock,q)
  if state or input or pending or bench or hand.waiting then return end
  local reason=available(true)
  if reason then status=reason return end
  if not benchDB then status='测试存档不可用' return end
  if q and not continuation(q,index) then status='续测条件已变化' return end
  local block=testBlock(q)
  if block then status=block return end
  if policy~='self' or not labKey() then status='车辆或赛道信息不足' return end
  local wear,why=W.begin(sim,car,physics,lock)
  if not wear then status=why return end
  local spec=Protocol.select(index)
  local parked=sim.raceSessionType==ac.SessionType.Practice and car.isInPit and car.speedMs<.05
  if (spec.paired or spec.id=='A' or spec.cold) and (car.lapCount or 0)>0 and not parked then
    status='请停稳回房再测' return
  end
  -- The game lap counter can be non-zero. start() snapshots it, primes a
  -- new outlap and creates fresh driver, timing, learning and trace state.
  bench=Bench.new()
  bench.spec,bench.wear=spec,wear
  bench.shadowEnabled=shadowEnabled
  if shadowEnabled then
    local ok,api=pcall(require,'./shadow')
    if ok then
      local ready,s=pcall(api.new)
      if ready then
        bench.observer,bench.shadow=api,s
        bench.recordPrediction=function(msg) T.note(recorder,msg) end
      end
    end
  end
  pastIndex=1
  bench.mode,bench.after,bench.freeze,bench.goal=hand.mode,hand.finishLap,freeze,goal
  hand.mode,freeze,goal='training',spec.fixed or false,spec.laps
  local ok,err=pcall(start,true,false,q)
  if not ok then release(tostring(err))
  elseif not input then restoreMode(status) end
end
local function beginSelection()
  if queue or state or input or pending or bench or hand.waiting or not selection[1] then return end
  if #selection>1 then
    if guard() or sim.raceSessionType~=ac.SessionType.Practice then status='请选离线单车练习' return end
    if not car.isInPit or car.speedMs>=.05 then status='请先停稳回房' return end
    queue=Q.new(selection,lockWear,ac.getCarID(0),ac.getTrackFullID('-'))
  end
  runBenchmark(selection[1],lockWear)
  if not input then cancelQueue(status) elseif queue then queue.armed=true end
end
-- Minimized AC can stop live updates before the pause bit changes.
-- A live background practice should continue normally.
local function suspended()
  return sim.isPaused or (not sim.isWindowForeground and not sim.isLive and not sim.isInMainMenu)
end
local function advance(dt)
  local q=queue
  -- Menus can freeze simulation time. Count elapsed real time for the
  -- pit handoff, never for lap timing or any driving decision.
  if os and os.preciseClock then
    local now=os.preciseClock()
    dt=q.stamp and now-q.stamp or 0
    q.stamp=now
  end
  local action,why=Q.step(q,dt,{
    eligible=visible and not guard() and sim.raceSessionType==ac.SessionType.Practice,
    car=ac.getCarID(0),track=ac.getTrackFullID('-'),focus=sim.isWindowForeground,
    speed=car.speedMs,x=car.position.x,z=car.position.z,
    stopped=car.speedMs>=0 and car.speedMs<.05,gas=car.gas,brake=car.brake,
    pit=car.isInPit,menu=sim.isInMainMenu,paused=suspended(),
    ready=not available(true) and drivingView()})
  local function interrupt(why)
    -- Preselect only unstarted items. No auto-resume after a cancellation.
    selection={}
    for i=q.pos,#q.items do selection[#selection+1]=q.items[i] end
    cancelQueue(why)
  end
  if action~=q.lastAction or not action then
    ac.log(('AD transition item=%d phase=%s action=%s lap=%d pit=%s menu=%s v=%.4f gas=%.4f brake=%.4f age=%.3f distance=%.4f still=%.3f peak_v=%.4f peak_distance=%.4f foreground=%s'):format(
      q.pos,q.phase,action or why,car.lapCount,tostring(car.isInPit),tostring(sim.isInMainMenu),car.speedMs,car.gas,car.brake,
      q.age,math.sqrt((car.position.x-q.x)^2+(car.position.z-q.z)^2),q.still,q.peakSpeed,q.peakDistance,tostring(sim.isWindowForeground)))
    q.lastAction=action
  end
  if not action then interrupt(why)
  elseif action=='settle' then status='等待车身停稳'
  elseif action=='focus' then status='回到游戏继续'
  elseif action=='release' then status='等待刹车释放'
  elseif action=='enter' then
    if not ac.tryToStart or not ac.tryToStart(false) then interrupt('进入驾驶失败') end
  elseif action=='launch' then
    lockWear=q.lock
    runBenchmark(q.items[q.pos],q.lock,q)
    if not input then interrupt(status) end
  else status=not drivingView() and '请切驾驶视角' or '已回房 · 等待续测' end
end
local function requestDrive()
  if hand.mode=='seamless' then
    device=nil
    log(('seamless request gas=%.3f brake=%.3f kmh=%.1f'):format(car.gas,car.brake,car.speedKmh))
  end
  if hand.mode=='training' and goalError then
    status='请输入 0 至 999 的整数'
    return
  end
  local reason=guard()
  if reason then status=reason return end
  if sim.isInMainMenu and (car.isInPit or car.isInPitlane) then
    if not sim.isWindowForeground or car.speedMs>.5 then status='Stop in foreground' return end
    if not ac.tryToStart(false) then status='请先点游戏开始 / Press Start' return end
    pending={age=0,layout=ac.getTrackFullID('-'),id=ac.getCarID(0),kind=sim.raceSessionType}
    status='等待驾驶舱 / Waiting'
    return
  end
  beginDrive()
end

local function transmit(d,c,dt)
  d.shiftAdvantage,d.paidShift=nil,nil
  if car.autoShift or d.gearRequest and d.gearRequest~=0 then
    input.clutch=1
    return
  end
  local before=d.shift
  local dir,clutch=G.step(d,{s=c.s,gear=car.gear,rpm=car.rpm,limiter=car.rpmLimiter,count=car.gearCount,
    adaptiveLaunch=policy=='self',autoClutch=car.autoClutch,hPattern=car.hShifter,gas=d.gas,brake=d.brake,v=c.v,spin=c.spin,
    rearLock=c.rearLock,lockSlip=c.lockSlip,actualGas=c.actualGas,lat=math.abs(c.lat),assisted=c.assisted,
    currentKmh=d.gears[car.gear],nextKmh=d.gears[car.gear+1],lowerKmh=d.gears[car.gear-1],override=c.override or (d.recovery and car.gear<=1)},dt)
  if before and not d.shift and car.gear==before.target then
    ac.log(('AD51 accepted t=%.3f gear=%d rpm=%.0f kmh=%.1f clutchCmd=%.2f elapsed=%.3f'):format(
      d.time,car.gear,car.rpm,c.v*3.6,clutch,before.age))
  end
  if d.downResult then
    local r=d.downResult
    event(('downshift from=%d peakRatio=%.3f excess=%.3f slide=%s'):format(r.from,r.peak,r.extra,tostring(r.slid==true)))
    d.downResult=nil
  end
  input.clutch=clutch
  if d.hillLaunch and not car.autoClutch and car.gear==1 then
    input.clutch=math.max(.14,math.min(.85,((car.rpm or 0)-500)/3800))
  end
  if d.shift and d.shift.direct and d.shift.age<=.012 and car.gear==d.shift.from then
    input.requestedGearIndex=d.shift.target
  end
  if d.refused then
    local f=d.refused
    event(('shift timeout from=%d expected=%d actual=%d count=%d'):format(f.from,f.target,f.actual,f.count))
    d.refused=nil
  end
  if dir~=0 then
    ac.log(('AD51 request t=%.3f from=%d to=%d rpm=%.0f kmh=%.1f clutchCmd=%.2f high=%.3f'):format(
      d.time,car.gear,car.gear+dir,car.rpm,c.v*3.6,clutch,d.limiterTime or 0))
    if d.shift.direct then input.requestedGearIndex=d.shift.target
    else input.gearUp,input.gearDown=dir>0,dir<0 end
    event(('shift request %d to %d rpm=%.0f direct=%s'):format(car.gear,car.gear+dir,car.rpm,tostring(d.shift.direct)))
  end
  -- Independent guard for a stuck limiter even when a shift was never armed.
  local stuck=not d.recovery and car.gear>0 and car.gear<(car.gearCount or 0)
    and (car.rpmLimiter or 0)>1000 and (car.rpm or 0)>.95*car.rpmLimiter
    and d.gas>.85 and c.spin<.12 and c.v>10
  d.limiterTime=stuck and (d.limiterTime or 0)+dt or 0
  if d.limiterTime>2.5 then d.shiftFault=true end
  if d.limiterTime>9 then d.shiftAbort=true end
  if d.shiftFault then d.dirty=true end
  if d.blocked then status='检查换挡 / Shift refused' end
  if d.shiftAbort and not d.finishing then
    d.finishing,d.dirty=true,true
    input.gas=0
    input.gearUp,input.gearDown,input.requestedGearIndex=false,false,0
    event('shift failure: controlled finish')
  end
  if d.shift and car.hShifter then input.gas=0 end
end

-- Match the controller's XZ steering sign even on banked surfaces.
local function clearance(pit,c,range)
  local p,f,u,s=car.position,car.look,car.up,car.side
  if s.z*f.x-s.x*f.z<0 then s=s*(-1) end
  local point,normal=vec3(),vec3()
  local function ray(x,z,dx,dz,length,height)
    local origin=p+u*(.16+height)+f*x+s*z
    normal.y=0
    local hit=physics.raycastTrack(origin,f*dx+s*dz,length,point,normal)
    return hit,normal.y
  end
  if pit then
    -- A pitching car must not aim the entire corridor into the road.
    local norm=math.sqrt(f.x*f.x+f.z*f.z)
    if not (norm>.5) then return 0,'unknown','pose' end
    local fx,fz=f.x/norm,f.z/norm
    local origin,direction=vec3(),vec3()
    local function cast(x,y,z,dx,dy,dz,len)
      origin.x,origin.y,origin.z=p.x+x*fx-z*fz,p.y+y,p.z+x*fz+z*fx
      direction.x,direction.y,direction.z=dx*fx-dz*fz,dy,dx*fz+dz*fx
      normal.y=0
      local hit=physics.raycastTrack(origin,direction,len,point,normal)
      return hit,normal.y
    end
    return P.scan(P.terrainRay(cast),track.vehicle,pit,c,range)
  end
  return D.scan(ray,track.vehicle)
end

-- The engineering display is sampled independently of rendering and focus.
-- Only the indicated speed/gear, own commands, time and wheel feedback enter
-- the estimators. Controller and simulator details below gate bad intervals.
local function instrument(d,c)
  local b,cfg=d.t.dash,d.t.vehicle
  local reason=d.t.freeze and 'frozen' or d.pit and 'pit' or d.recovery and 'recovery'
    or d.finishing and 'finish' or d.resetWait and 'reset' or d.shift and 'shift'
    or d.shiftFault and 'fault' or d.resumeTime and 'handover' or c.override and 'manual'
    or (input.clutch or 1)<=.95 and 'clutch'
    or not drivingView() and 'camera'
  if type(car.ffbFinal)=='number' then
    if not reason and d.lastForce and math.abs(car.ffbFinal-d.lastForce)>.32 then d.shockAt=d.time end
    d.lastForce=car.ffbFinal
    d.wheelShock=d.shockAt and d.time-d.shockAt<.35
  end
  local time=type(car.timestamp)=='number' and car.timestamp*.001 or d.time
  Dash.step(b,time,car.speedKmh,car.gear,input.gas,input.brake,input.steer,reason,
    cfg.thrust,cfg.braking,not d.foreground,car.ffbFinal,car.ffbMultiplier)
  if d.tyres then
    local t,a=d.tyres,d.axles
    Tyres.sample(t,time,car.speedKmh,car.gear,input.gas,input.brake,input.steer,reason or d.mixed or d.dirty)
    if not reason and not d.dirty and not d.mixed and a.requestGas then
      local err=math.abs(a.requestGas-input.gas)+math.abs(a.requestBrake-input.brake)
      Budget.account(t,a,input.gas,input.brake)
      if a.corrected then t.softened=t.softened+1 end
      if not t.peak or err>t.peak.err then
        t.peak={err=err,k=math.floor(car.speedKmh+.5),g=a.requestGas,b=a.requestBrake,x=input.gas,y=input.brake,
          reason=d.limit=='traction' and 'traction' or d.locked and 'lock' or d.filter~='none' and d.filter or d.limit or '-'}
      end
    end
  end
  if d.trace then
    local ok,err=pcall(Trace.step,d.trace,d,c,input,traceLog)
    if not ok then
      d.trace=nil
      ac.log('AD45 trace disabled '..tostring(err))
    end
  end
end

local function trialFrame(tests,d,c)
  local t=d.t
  local a,b=t.p[d.index],t.p[(d.index+1)%t.n]
  local dx,dz=b.x-a.x,b.z-a.z
  local heading=(math.atan2 or math.atan)(dx*c.fz-dz*c.fx,dx*c.fx+dz*c.fz)
  Trials.frame(tests,{distance=c.s%1*t.length,time=d.time,heading=heading,
    left=a.freeLo,right=a.freeHi,shock=d.wheelShock,
    offset=d.error,lineOffset=d.lineOffset,lineRequest=d.lineRequest,merging=d.merging,speed=c.v,gear=c.gear,rpm=c.rpm,status='ok',
    forwardX=c.fx,forwardZ=c.fz,
    gas=input.gas,brake=input.brake,steer=input.steer,observedGas=c.actualGas,
    driveLayout=t.vehicle.drive,carryRoom=d.carryRoom,
    drive=d.thrust,stop=d.stopping,drag=d.overrun,gasRoom=d.gasRoom,pedalTrial=d.pedalTrial,
    rawGas=d.rawGas,liftRoom=d.liftRoom,liftActive=d.pedal063=='lift',baseGas=d.baseGas,exitRoom=d.exitRoom,gasTest=d.gasTest,
    ffb=type(car.ffbFinal)=='number' and car.ffbFinal or nil,
    interrupted=d.shift~=nil or c.disconnected or c.assisted or c.out>0 or c.override
      or d.merging or d.resumeTime~=nil or (input.clutch or 1)<.95,
    observedBrake=c.actualBrake,limit=d.limit or '-',filter=d.filter or '-'})
end

local function tick(dt)
  if state.finishing and car.isInPit and car.speedMs<.05 then release('Parked in pits') return end
  local reason=available()
  if reason then
    if reason=='Enter cockpit' then
      ac.log(('AD unavailable paused=%s menu=%s live=%s dt=%s'):format(
        tostring(sim.isPaused),tostring(sim.isInMainMenu),tostring(sim.isLive),tostring(dt)))
    end
    release(reason)
    return
  end
  if dt<=0 then
    if state.t.dash then Dash.interrupt(state.t.dash,'clock') end
    if dt<0 then experiment(state,Trials.gate,'clock-gap',0,false) end
    return
  end
  local d=state
  if bench and bench.result=='进行中' and not d.finishing then
    local checked,good=pcall(W.step,bench.wear,sim,car,physics,dt)
    if not checked or not good then
      bench.wear.active,bench.wear.failed,bench.changed=false,true,true
      d.finishing,d.dirty=true,true
      event('wear condition lost, stopping')
    end
    local stamp=car.timestamp
    local span=stamp and bench.lastStamp and stamp-bench.lastStamp
    if dt>.2 or span and (span<0 or span>200) then bench.gapThis=true end
    bench.lastStamp=stamp
    if d.error and not d.pit and not d.recovery and dt<=.2 then
      bench.errTime=(bench.errTime or 0)+dt
      bench.errSum=(bench.errSum or 0)+dt*math.abs(d.error)
    end
  end
  -- A render update may arrive before the next physics step. Do not
  -- clear an unconsumed edge or reassert a flag already consumed by AC.
  if not d.shift or d.shift.age+dt>.012 or car.gear~=d.shift.from then
    input.gearUp,input.gearDown=false,false
  end
  if sim.isWindowForeground~=d.foreground then
    d.foreground=sim.isWindowForeground
    ac.log('AIDriver focus='..tostring(d.foreground))
  end
  if d.resetWait then
    if track.dash then Dash.interrupt(track.dash,'reset') end
    d.resetWait=d.resetWait+dt
    if d.resetWait>5 then release('Reset unavailable') return end
    if not d.resetSeen or d.resetWait<.8 then return end
    d.resetWait,d.resetSeen,d.recovery,d.mode=nil,nil,nil,nil
    d.last,d.index,d.stall,d.integral,d.accel,d.discontinuity=nil,nil,0,0,0,true
    d.steer,d.gas,d.brake=0,0,0
    d.lap,d.lastCross,d.dirty=car.lapCount,nil,true
    d.awaitStart,d.firstLine=nil,nil
  end
  local load,slip,grip,spin,cold,lockSlip,rearLock=0,0,0,0,0,0,0
  for i=0,3 do
    local w=car.wheels[i]
    local n=math.max(0,w.load)
    load=load+n
    -- CSP normalized slip can exceed 800000 at full lock. Bound its
    -- contribution to the filtered feedback only, retain the raw observer.
    slip=slip+n*math.min(4,math.abs(w.ndSlip))
    grip=grip+n*w.surfaceGrip
    if i>=2 and n>150 then rearLock=math.max(rearLock,-w.slipRatio) end
    if n>150 then lockSlip=math.max(lockSlip,-w.slipRatio) end
    if w.tyreOptimumTemperature and w.tyreOptimumTemperature>0 and w.tyreCoreTemperature then
      cold=math.max(cold,w.tyreOptimumTemperature-w.tyreCoreTemperature)
    end
    local drive=track.vehicle.drive
    if (i<2 and drive~='RWD') or (i>=2 and drive~='FWD') then
      spin=math.max(spin,w.slipRatio)
    end
  end
  grip=grip/math.max(1,load)
  if grip<=0 then grip=1 end
  local v=car.speedMs
  local pos,look=car.position,car.look
  local c={x=pos.x,y=pos.y,z=pos.z,fx=look.x,fz=look.z,v=v,s=car.splinePosition,
    clock=car.timestamp,rpm=car.rpm,limiter=car.rpmLimiter,lat=car.acceleration.x*9.81,disconnected=d.shift~=nil or (input.clutch or 1)<.85,
    gear=car.gear,forward=car.velocity and car.velocity:dot(look) or nil,
    unstable=load<=100 or (car.up and car.up.y<.5),clearance=car.up and clearance or nil,
    grip=math.min(1,grip)*math.max(.55,sim.roadGrip),slip=slip/math.max(1,load),
    rearLock=rearLock,spin=v>4 and spin or 0,launchSpin=spin,out=car.wheelsOutside,lockSlip=v>6 and lockSlip or 0,
    actualGas=car.gas,actualBrake=car.brake,assisted=car.tractionControlInAction or car.absInAction}
  -- Pedal telemetry can trail the commanded value during a fast lift or shift.
  d.brakeOverride=(car.brake>d.brake+.3 and d.brake<.08) and d.brakeOverride+dt or 0
  -- Auto-blip can raise car.gas under braking without any physical input.
  d.throttleOverride=(car.gas>d.gas+.35 and d.gas<.1 and ac.isControllerGasPressed())
    and d.throttleOverride+dt or 0
  if d.brakeOverride>=.07 then yieldCar('Brake takeover',true) return end
  if d.throttleOverride>=.16 then yieldCar('Throttle takeover',true) return end
  if hand.mode=='seamless' and device and sim.isWindowForeground then
    local p=physical()
    if not p then
      event('physical device lost, stopping solo drive')
      d.stopAfter,d.finishing,d.dirty=nil,true,true
    elseif H.touch(hand,p,dt) then yieldCar('Physical takeover',true) return end
  end
  c.override=d.brakeOverride>0 or d.throttleOverride>0
  if d.pitRequest then
    input.steer,input.gas,input.brake,input.requestedGearIndex=0,0,.55,0
    d.brake=.55
    d.waited=(d.waited or 0)+dt
    if d.waited>5 then status='保持制动 / Pit unconfirmed' end
    return
  end
  if d.pit and not d.finishing then
    if track.dash then Dash.interrupt(track.dash,'pit') end
    c.box,c.inPit=car.isInPit,car.isInPit or car.isInPitlane
    c.limitKmh=within(sim.pitsSpeedLimit,5,150,40)
    if not c.clearance then c.clearance=function() return 0,'unknown','pose' end end
    if not c.inPit then
      local ref=ac.trackProgressToWorldCoordinate(c.s)
      c.onRoute=P.joinable(track,c,ref)
    end
    local merged=P.step(d,c,dt,track.vehicle)
    local pit=d.pit
    if pit.reason and (merged or d.time>=(pit.nextReport or 0)) then
      pit.nextReport=d.time+1
      log(('PIT kmh=%.1f target=%.1f limit=%.1f reason=%s scan=%s metres=%.1f join=%s cause=%s'):format(
        v*3.6,d.target*3.6,c.limitKmh,pit.reason,pit.scan or 'none',pit.front or 0,tostring(merged),pit.cause or '-'))
    end
    status=d.pit.hold and '已制动，请接管 / Hold' or '驶出维修区 / Pit exit'
    input.steer,input.gas,input.brake=d.steer,d.gas,d.brake
    input.requestedGearIndex=0
    if car.gear==0 and not d.pit.hold and c.v<1 then
      if d.time<.35 then input.requestedGearIndex=1
      elseif d.time>=d.shiftAt then
        input.gearUp=true
        d.shiftAt=d.time+.65
      end
    end
    transmit(d,c,dt)
    if merged then
      d.pit,d.lastCross,d.lap,d.gameValid=nil,nil,car.lapCount,car.isLapValid
      d.throttleOverride,d.brakeOverride=0,0
      if bench then bench.pitTime=d.time end
      event('Pit exit joined')
    end
    return
  end
  local prior=d.mode
  if d.repeatStop and not d.finishing then
    d.stopAfter,d.finishing,d.dirty=nil,true,true
  end
  if d.stopAfter and (d.recovery or d.time-d.stopAfter.time>math.max(300,track.length/8)) then
    d.stopAfter,d.finishing,d.dirty=nil,true,true
    event('finish-lap interrupted, controlled finish')
  end
  if memory or track.dash then
    local mismatch=(track.bankKey and transferKey()~=track.bankKey) or wet()~=d.wetStart or math.abs(sim.roadGrip-d.gripStart)>.035
    local currentProfile=track.dash and labKey()
    if track.dash and currentProfile~=profile then
      if not track.freeze and not d.tyres then pcall(Dash.save,track.dash) end
      profile=currentProfile
      track.dash=Dash.open(profile,learningStorage,car.ffbMultiplier)
      Budget.clear(d.axles)
      if d.tyres then
        d.tyres,d.gripBanks=Tyres.new(),{}
        Dash.checkpoint(track.dash)
      end
      d.wetStart,d.gripStart=wet(),sim.roadGrip
      track.vehicle.envelope=Capability.build(track.dash,track.vehicle,within(car.gearCount,1,12,6))
      mismatch=true
      event('dashboard profile changed')
    end
    if mismatch then
      if bench then bench.changed=true end
      d.recalled,d.practiceStore=nil,nil
      d.changed,d.mixed,d.stable=true,true,0
    elseif d.changed then
      d.stable=d.stable+dt
      if d.stable>=5 then d.changed=false end
    end
    local ceiling=math.min(d.changed and .97 or 1,1-math.min(.05,math.max(0,cold-15)*.001))
    if c.slip>1.5 or c.spin>.18 then
      d.condition=math.max(.90,d.condition-.08*dt)
    else d.condition=math.min(ceiling,d.condition+.012*dt) end
  end
  d.probe=nil
  if d.trials and not d.trials.disabled then
    local t=d.trials
    local gap=dt>.20 or (c.clock and t.clock and (c.clock<t.clock or c.clock-t.clock>200))
    local backward=c.clock and t.clock and c.clock<t.clock
    t.clock=c.clock
    local stop=(d.finishing or d.stopAfter) and 'finish' or d.changed and 'profile' or d.mixed and not d.verifiedClock and 'clock-gap'
      or d.shiftFault and 'gearbox' or c.override and 'takeover'
      or gap and 'clock-gap' or not drivingView() and 'camera'
    local eligible=not d.pit and not d.dirty and not d.recovery
    experiment(d,Trials.gate,stop,dt,eligible and c.v>=5)
    if backward or car.isLapValid==false and car.lapCount==d.lap then
      t.restoreAge,t.restore=nil,nil
      if backward then t.closed=nil end
    end
    if not eligible then t.short.pending,t.feedback,t.recent,t.outlap=nil,nil,nil,nil end
    if not t.paused and t.ready and eligible then experiment(d,Trials.prepare,d,c) end
  end
  if d.pit then
    d.gas,d.brake,d.time=0,.55,d.time+dt
  else
    D.step(d,c,dt)
    if track.dash and hand.mode=='training' and Approach.repeatStop(d,c) then
      d.repeatStop=true
      event(('repeat stop lap=%d s=%.5f'):format(d.lap,c.s))
    end
  end
  if d.corner and not d.mixed and not d.finishing and not d.pit and not d.stopAfter and not d.changed and not c.override then
    local ok,changed=pcall(Corner.observe,d.corner,d,c,dt)
    if not ok then
      if bench then bench.disabled=true end
      d.corner,d.recalled=nil,nil
      experiment(d,Trials.abort,'profile')
    elseif changed and d.recalled then
      Protocol.retreat(d.recalled,c.s*track.length,d.recovery and d.corner.approaches)
    elseif changed and d.trials and d.trials.ready then d.probe=nil experiment(d,Trials.invalidate,c.s*track.length,d.recovery and d.corner.approaches) end
  elseif d.changed then
    d.corner=nil
  end
  if d.trials and d.trials.ready and not d.trials.disabled then
    local failed=d.recovery and 'rescue' or d.gap and 'clock-gap' or
      (car.isLapValid==false and car.lapCount==d.lap) and 'invalid-lap'
    if failed then d.probe=nil experiment(d,Trials.abort,failed) end
  end
  local clockSpan=d.gap and d.gap.verified and d.gap.seconds
  if d.gap then
    if bench then bench.gapThis=true end
    if d.trials then d.trials.short.pending=nil end
    event(('reacquired dt=%.3f metres=%.1f verified=%s'):format(d.gap.seconds,d.gap.metres,tostring(d.gap.verified)))
    d.gap=nil
  end
  if not d.finishing then
    if c.out>0 and not d.wide then
      d.wide=true
      event(('edge t=%.2f lap=%d s=%.5f kmh=%.1f out=%d'):format(d.time,d.lap,c.s,v*3.6,c.out))
    elseif c.out==0 then d.wide=false end
    d.maxOut=math.max(d.maxOut or 0,c.out)
    local lost=d.lap==car.lapCount and d.gameValid==true and car.isLapValid==false
    local rescue=d.mode and not prior
    if lost or rescue then
      local section=math.floor(c.s%1*36)
      if d.lastIssue~=section then
        if not track.dash and not track.freeze then S.noteIncident(track,c.s) end
        d.lastIssue=section
      end
      event(('incident t=%.2f lap=%d section=%d s=%.5f kmh=%.1f target=%.1f out=%d slip=%.2f cause=%s'):format(
        d.time,d.lap,section+1,c.s,v*3.6,(d.target or 0)*3.6,c.out,c.slip,lost and 'invalid' or 'recovery'))
    end
    d.gameValid=car.isLapValid
  end
  if not d.finishing and not d.recovery and d.preview and d.plannedLimit then
    if d.brake>.05 and not d.braking then
      d.braking=true
      if d.reserve then
        event(('brake start t=%.3f s=%.5f kmh=%.1f policy=%s limit=%s distance=%.1f entryKmh=%.1f reserve=%.2f coast=%.2f engine=%.2f'):format(
          d.time,c.s,c.v*3.6,policy,d.limit,d.preview,d.envelope*3.6,d.reserve,d.coast,d.engine))
      else
      event(('brake start t=%.3f s=%.5f kmh=%.1f target=%.1f limit=%s plan=%s previewM=%.1f envelopeKmh=%.1f factor=%.3f'):format(
        d.time,c.s,c.v*3.6,d.target*3.6,d.limit,d.plannedLimit,d.preview,d.envelope*3.6,d.factor))
      end
    elseif d.brake<.01 then d.braking=false end
  else d.braking=false end
  diagnostic(Archive.sample,d,c,input.clutch)
  if track.search and not d.finishing and not d.pit then
    Search.observe(track.search,c.slip,d.pathError or d.error,dt)
  end
  if memory and not d.finishing then M.observe(lapRisk,c.s,d.error,c.slip) end
  if d.finishing then
    if track.dash then Dash.interrupt(track.dash,'finish') end
    if d.trace then pcall(Trace.flush,d.trace,traceLog) end
    d.dirty=true
    d.rescue=false
    d.gearRequest=nil
    if d.recovery and v<1 and not d.locked then d.brake=.55 end
    d.still=(v<.05 and dt<=.22) and (d.still or 0)+dt or 0
    input.steer,input.gas,input.brake,input.requestedGearIndex=d.steer,0,d.brake,0
    input.gearUp,input.gearDown=false,false
    input.clutch=v<4 and 0 or 1
    status='收车制动 / Stopping'
    if d.still>=1.5 and not d.pitRequest then
      d.pitRequest=true
      d.parkingBrake=input.brake
      local success,accepted=pcall(ac.tryToTeleportToPits)
      d.accepted=success and accepted
      event('return to pits accepted='..tostring(d.accepted))
    end
    if d.pitRequest then
      status=d.accepted and '等待回房确认 / Waiting' or '保持制动 / Pit unavailable'
    end
    return
  end
  local r=d.recovery
  if r then d.hadRescue=true end
  if r and r.left and (prior~=d.mode or d.time>=(r.nextProbe or 0)) then
    r.nextProbe=d.time+.5
    ac.log(('AIDriver probe t=%.2f front=%.2f rear=%.2f left=%.2f right=%.2f ground=%d offset=%.2f turn=%d backed=%.2f try=%d forward=%.2f rpm=%.0f hill=%s noGain=%.2f'):
      format(d.time,r.front,r.rear,r.left,r.right,r.ground,d.error,r.exit or r.turn,r.reverse,r.attempts,
        c.forward or 0,car.rpm or 0,tostring(d.hillLaunch==true),r.elapsed-r.lastGain))
  end
  if d.mode~=prior then
    event(('recovery=%s offset=%.2f out=%d'):format(d.mode or 'Complete',d.error,c.out))
    if not d.mode then
      D.plan(track,pace)
    end
  end
  status=d.mode or (d.foreground and '驾驶中  /  Active' or '后台驾驶  /  Background')
  if d.rescue and not d.repeatStop and v<.7 then
    d.rescue=false
    if rescueEnabled and not d.didReset and ac.isCarResetAllowed() then
      input.gas,input.brake,input.steer,input.requestedGearIndex=0,0,0,0
      d.didReset,d.resetWait,d.dirty=true,0,true
      status='救援  /  Reset'
      event('recovery=Reset')
      ac.resetCar()
      return
    end
    status='受阻  /  Manual needed'
  end
  d.peakLat=math.max(d.peakLat,math.abs(car.acceleration.x))
  -- Assistance flags can be false in neutral. Confirm actual gear feedback.
  input.requestedGearIndex=d.gearRequest or 0
  -- Some automatic presets ignore direct reverse. Only pulse sequential
  -- shifts at rest and wait for gear telemetry before applying power.
  if input.requestedGearIndex~=0 and v<.3 then
    if d.request~=input.requestedGearIndex then
      d.request,d.pulseAt=input.requestedGearIndex,d.time+.40
    end
    if d.time>=d.pulseAt then
      input.requestedGearIndex=0
      if d.request<car.gear then input.gearDown=true
      elseif d.request>car.gear then input.gearUp=true end
      d.pulseAt=d.time+.55
      ac.log(('AIDriver shift=%d to=%d'):format(car.gear,d.request))
    end
  else d.request=nil end
  if car.gear==0 and v<1 and not d.request and not c.unstable then
    d.neutralTime=(d.neutralTime or 0)+math.min(dt,.1)
    if d.neutralTime<.35 then input.requestedGearIndex=1
    elseif d.time>=d.shiftAt then
      input.gearUp=true
      d.shiftAt=d.time+.65
    end
  else d.neutralTime=0 end
  input.steer=d.steer
  input.gas=d.gas
  input.brake=d.brake
  transmit(d,c,dt)
  if bench then Bench.response(bench,d,dt) end
  if d.resumeTime then
    d.resumeTime=d.resumeTime+dt
    local alpha=math.min(1,d.resumeTime/.35)
    input.steer=input.steer*alpha
    input.gas=input.gas*alpha
    if alpha>=1 then d.resumeTime=nil end
  end
  if bench and bench.shadow and bench.result=='进行中' then
    local s=bench.shadow
    if d.pit or d.recovery or d.finishing or d.resetWait or d.resumeTime or d.gap or d.discontinuity
        or not (d.firstLine or d.lastCross) or car.lapCount~=d.lap or c.override or dt>.1
        or not drivingView() or car.isInPitlane or car.isInPit then
      bench.observer.cut(s)
    else
      bench.observer.frame(s,car.timestamp,car.speedKmh,input.gas,input.brake,input.steer,
        bench.recordPrediction,track.dash.model,car.gear,track.vehicle.thrust,track.vehicle.braking)
    end
  end
  PedalSearch.executed(d,input.gas,input.brake)
  if track.dash then instrument(d,c) end
  if d.trials and not d.trials.disabled and not d.trials.paused and not d.pit
      and not d.recovery and not d.finishing and not d.mixed and not d.dirty and not c.override then
    experiment(d,trialFrame,d,c)
  end
  if car.gas>.05 then d.hasGas=true end
  assert(not Controls.lost(d,c,input,dt),'Control input not accepted')
  local beam=LapClock.start(d,c,car.lapCount,dt,track.length,clockSpan)
  local crossed=car.lapCount~=d.lap
  local credited=false
  if beam then
    if d.recalled then d.recalled.ready=true end
    if d.tyres then Tyres.resetLap(d.tyres) end
    if d.verifiedClock and not d.changed then d.mixed,d.verifiedClock=false,nil end
    if bench then bench.gapThis=nil end
    log(('TIMING_START count=%d m=%.1f t=%.3f'):format(d.lap,d.firstLine,d.time))
    d.peakError,d.peakSlip,d.peakLat,d.hasGas=0,0,0,false
    if d.trials and not d.trials.ready and (not d.trials.paused or d.trials.pauseReason=='clock-gap') then
      experiment(d,Trials.cross,track.dash.model,false,d.goal>0 and d.goal or nil,false,true)
    end
  end
  if car.lapCount~=d.lap then
    local used,why,saved=pace,'partial','skipped'
    if d.recalled then d.recalled.ready=true end
    local covered,attempt,complete=LapClock.finish(d,car.lapCount,track.length)
    if d.goal>0 and car.lapCount~=d.lap+1 then
      d.finishing,d.dirty=true,true
      input.gas,input.gearUp,input.gearDown,input.requestedGearIndex=0,false,false,0
      event('training lap counter discontinuity, stopping')
    end
    if attempt and hand.mode=='training' then
      d.attempts=d.attempts+1
      event(('training attempt=%d goal=%d'):format(d.attempts,d.goal))
    end
    local timed,ok=LapClock.verdict(complete,car.isLastLapValid,car.previousLapTimeMs,d.hasGas,d.dirty)
    gripCross(d,ok and not d.mixed and not d.shiftFault and not d.changed and not d.hadRescue,attempt)
    if d.trials then
      experiment(d,Trials.cross,track.dash.model,ok and not d.mixed and not d.shiftFault,
        d.goal>0 and d.goal-d.attempts or nil,timed and not d.changed and not d.shiftFault and (not d.mixed or d.verifiedClock) and not d.discontinuity)
    end
    event(('verdict lap=%d gameValid=%s cuts=%s maxOut=%d recovery=%s'):format(
      car.lapCount,tostring(car.isLastLapValid),tostring(car.lastLapCutsCount),d.maxOut or 0,tostring(d.hadRescue==true))..' clean='..tostring(ok))
    if attempt and d.practiceStore then
      local success,n,err=pcall(LocalMemory.save,d,ok and not d.gripReview)
      if not success or err then
        event('local memory write failed')
        d.practiceStore=nil
      elseif n then event('local memory saved cells='..n) end
    end
    if bench and attempt then
      if bench.spec.id=='A' and d.attempts==bench.budget
          and (not d.trials or d.trials.practice~=bench.practice or d.gripReview
            or d.trials.disabled and not d.trials.budgetClosed) then
        bench.practice=nil
      end
      if not bench.spec.fixed and (not d.trials or d.trials.disabled and d.attempts<d.goal) then bench.disabled=true end
      local gap=bench.gapThis
      local wrote=pcall(Bench.lap,bench,d.attempts,car.previousLapTimeMs,timed,d.hadRescue,track.dash.model,
        ok and not d.mixed and not d.shiftFault and not d.changed and not d.discontinuity)
      if wrote then
        T.lap(recorder,d.attempts,car.previousLapTimeMs or 0,timed,bench.clean[d.attempts],gap,bench.rows)
      end
      if not wrote then
        status='测试记录失败，收车'
        ac.log('ADBench write failed')
        d.finishing,d.dirty=true,true
      end
    end
    credited=timed
    if timed then
      last=car.previousLapTimeMs
      best=best==0 and last or math.min(last,best)
      valid=valid+1
    end
    if ok then
      if not track.freeze and not d.mixed then S.cleanLap(track) end
      why='hold'
      if track.dash then why=track.freeze and 'fixed' or 'response'
      elseif d.changed then pace,why=math.min(pace,.92),'surface'
      elseif d.mixed then why='mixed'
      elseif policy~='legacy' or d.peakError<2 and d.peakSlip<1.45 then
        why='clean'
        if policy=='legacy' then pace=math.min(1.28,pace+.035) end
      elseif d.peakError>3 or d.peakSlip>1.8 then
        why=d.peakError>3 and 'offset' or 'slip'
      end
    elseif complete then why=d.shiftFault and 'gearbox' or d.dirty and 'recovery' or 'invalid' end
    if track.search and attempt then
      local s=track.search
      local decision
      local exposure=s.exposure or 0
      if d.changed then
        pace=math.min(used,.92)
        track.search=Search.new(pace)
        decision='surface'
      else
        pace,decision=Search.update(s,used,{valid=ok,ms=car.previousLapTimeMs,
          skip=d.mixed or d.shiftFault or d.stopAfter or d.finishing or (not complete and not d.dirty)})
      end
      event(('search decision=%s used=%.5f next=%.5f accepted=%.5f upper=%.5f exposure=%.4f'):format(
        decision,used,pace,track.search.best or 0,track.search.upper or 0,exposure))
      if ok and not d.mixed then why=decision end
      d.pace=pace
    end
    local eligible=policy~='legacy' or d.peakError<2 and d.peakSlip<1.45
    if not track.dash and ok and eligible and not track.freeze and (not track.search or track.search.best==used)
      and not d.mixed and not d.shiftFault then
      local success,written=pcall(saveLap,used)
      saved=not success and 'error' or written and 'saved' or 'ineligible'
      if saved=='saved' and not pcall(writeTransfer) then event('transfer save failed') end
    end
    d.evidence,d.coasting=nil,nil
    d.lastIssue,d.maxOut=nil,0
    local detail
    if track.dash then
      local m=track.dash.model
      if not track.freeze and Dash.save(track.dash) then saved='saved' end
      local b=track.dash
      detail=('samples=%d preMAE=%.3f gaps=%d fgFit=%d bgFit=%d wheel=%d clipped=%d cue=%s'):format(
        m.n,m.mae,m.gaps,b.fg,b.bg,b.ffb.n,b.ffb.clipped,b.ffb.status or 'idle')
      local summary={}
      for g=1,12 do
        local a=b.perGear[g]
        if a then summary[#summary+1]=('%d=%d/%d/%d'):format(g,a[1],a[2],a[3]) end
      end
      local z=b.ffb.estimate
      if z then
        traceLog(('wheel lap=%d lastKmh=%d steer=%.3f forceRatio=%.3f forceSE=%.3f cue=%s'):format(
          car.lapCount,z.kmh,z.steer,z.ratio,z.se,z.status))
        b.ffb.estimate=nil
      end
      traceLog(('coverage lap=%d reason=%s drive/brake/coast %s'):format(car.lapCount,b.reason,table.concat(summary,' ')))
    else detail=('pace=%.3f used=%.3f'):format(pace,used) end
    log(('CROSS count=%d valid=%s ACms=%d covered=%.1f maxError=%.2f slip=%.2f latG=%.2f %s why=%s memory=%s'):
      format(car.lapCount,tostring(timed),car.previousLapTimeMs,covered,d.peakError,d.peakSlip,d.peakLat,detail,why,saved))
    -- Never change the envelope midway through a reference/trial/reference set.
    local round=d.trials and d.trials.model and d.trials.round
    if track.dash and not track.freeze and not d.mixed and (not round or round~=d.capRound) then
      track.vehicle.envelope=Capability.build(track.dash,track.vehicle,within(car.gearCount,1,12,6))
      d.capRound=round
      ac.log(('AD51 envelope n=%d ffbBands=%d'):format(track.vehicle.envelope.n,track.vehicle.envelope.supported))
    end
    if track.dash and not track.freeze and not d.changed and not d.corner then
      d.corner=Corner.new(track.length,trialLog)
      if d.trials then d.trials.corner=d.corner end
    end
    if d.corner and (not d.trials or d.trials.disabled) then Corner.cross(d.corner,ok) end
    d.mixed,d.verifiedClock=d.changed,nil
    d.lap,d.lastCross,d.peakSlip,d.peakError,d.peakLat,d.hasGas=car.lapCount,d.progress,0,0,0,false
    d.hadRescue=d.recovery~=nil
    d.dirty=d.recovery~=nil or d.blocked~=nil or d.shiftAbort==true
    d.shiftFault=d.dirty and d.shiftFault or nil
    if d.stopAfter or (d.goal>0 and d.attempts>=d.goal) then
      d.finishing,d.dirty,d.stopAfter=true,true,nil
      input.gas=0
      input.gearUp,input.gearDown,input.requestedGearIndex=false,false,0
      event('finish lap crossed, stopping')
    end
    lapRisk={}
    D.plan(track,pace)
  end
  if sectors and not pcall(Sectors.update,sectors,car,beam,crossed,credited,
      (d.firstLine or d.lastCross) and not d.pit and not d.finishing and not d.discontinuity) then
    sectors=nil
    ac.log('AIDriver splits unavailable')
  end
  d.maxGas=math.max(d.maxGas or 0,d.gas)
  d.maxBrake=math.max(d.maxBrake or 0,d.brake)
  if d.time>=d.nextLog then
    d.nextLog=d.time+1
    log(('RUN t=%.2f s=%.4f m=%.1f kmh=%.1f target=%.1f err=%.2f steer=%.3f wheel=%.1f gas=%.2f/%.2f brake=%.2f/%.2f gear=%d out=%d slip=%.2f grip=%.2f bg=%d limit=%s condition=%.3f risk=%.2f pace=%s power=%.2f stopping=%.2f peakGas=%.4f peakBrake=%.4f mode=%s'):
      format(d.time,c.s,d.progress,v*3.6,d.target*3.6,d.error,d.steer,car.steer,d.gas,car.gas,d.brake,car.brake,car.gear,c.out,d.slip or 0,c.grip,d.foreground and 0 or 1,d.limit or 'unknown',d.condition,d.risk or 0,pace and ('%.3f'):format(pace) or 'NA',d.thrust or 0,d.stopping or 0,d.maxGas,d.maxBrake,d.mode or 'Drive'))
    d.maxGas,d.maxBrake=0,0
  end
end

local function finish(after)
  cancelQueue()
  if not state or state.finishing then return end
  if after and not state.recovery and not state.pit and not state.resetWait then
    state.stopAfter={time=state.time}
    event('finish scheduled at next crossing')
  else
    state.stopAfter,state.finishing,state.dirty=nil,true,true
    event('finishing solo session')
  end
end
local function toggle()
  if queue and not state then cancelQueue() return end
  cancelQueue()
  if pending then release('已取消 / Cancelled') return end
  local action=H.toggle(hand,state~=nil,state and state.finishing,state and state.pit)
  if action=='manual' then yieldCar('手动  /  Manual',false)
  elseif action=='start' then H.clear(hand) requestDrive()
  elseif action=='line' then finish(true)
  elseif action=='stop' then finish(false) end
end
local function clearStraight()
  if not track or car.gear<1 or car.speedMs<4 then return false,'等待前进' end
  if car.wheelsOutside~=0 then return false,'请回赛道' end
  if car.gas>.03 or car.brake>.03 then return false,'踏板未松开' end
  if math.abs(car.acceleration.x)>.18 or not car.localAngularVelocity
      or math.abs(car.localAngularVelocity.y)>.10 then return false,'车身未稳' end
  -- Compare against the nearest point on a segment, not a single sample
  -- of the racing line at the simulator spline coordinate.
  local i,dist=H.project(track,car.splinePosition,car.position)
  if not i or dist>3 then return false,'距参考线过远' end
  local a,b=track.p[i],track.p[(i+1)%track.n]
  if ((b.x-a.x)*car.look.x+(b.z-a.z)*car.look.z)<.98*a.ds then return false,'车头未对正' end
  for j=0,math.ceil(car.speedMs/track.step) do
    local p=track.p[(i+j)%track.n]
    if math.abs(p.k)*car.speedMs^2>2.2 then return false end
    if track.policy~='self' and (not p.v or p.v<car.speedMs*.98) then return false end
  end
  return true
end
-- A game pause suspends the current override only. Never create an
-- override here: release, reset, confirmed close and session changes win.
local function pauseFrame(d,dt)
  if bench and bench.shadow then bench.observer.cut(bench.shadow) end
  local p=d.gamePause
  local reason=guard()
  if reason then release(reason) return end
  if not p then
    p={car=ac.getCarID(0),layout=ac.getTrackFullID('-'),kind=sim.raceSessionType,
      stamp=car.timestamp,lap=car.lapCount}
    d.gamePause=p
    log('Pause held lap='..tostring(p.lap))
  end
  if p.car~=ac.getCarID(0) or p.layout~=ac.getTrackFullID('-') or p.kind~=sim.raceSessionType then
    release('Session reset')
    return
  end
  if suspended() then return end
  -- AC can still be rebuilding the physics timer on the first resume frames.
  if (not sim.isLive or not car.physicsAvailable) and not sim.isInMainMenu then
    p.wait=(p.wait or 0)+math.min(.1,math.max(dt,0))
    if p.wait<.3 then return end
  end
  d.gamePause=nil
  if p.lap~=car.lapCount and p.lap+1~=car.lapCount then
    release('Session reset')
    return
  end
  -- Ignore a render-time pause only if the physics clock proves that
  -- little or no simulation time elapsed. Preserve actual clock gaps.
  local span=p.stamp and car.timestamp and car.timestamp-p.stamp
  if dt>.2 and span and span>=0 and span<=200 then dt=span*.001 end
  log(('Pause ended lap=%s physics_ms=%s'):format(tostring(car.lapCount),tostring(span)))
  return dt
end
-- CSP can call FUNCTION_ON_HIDE during pause or loss of focus. Bind
-- this transient flag to the existing driver/parked queue, never a new run.
function script.windowHidden()
  local owner=state or queue
  if visible and owner and (state and input or not state and queue.phase=='parked')
      and (sim.isPaused or owner.gamePause or not sim.isWindowForeground) and not guard() then
    if state and suspended() and not state.gamePause then pauseFrame(state,0) end
    if not state then owner.stamp,owner.still=nil,0 end
    if not owner.pauseHidden then
      owner.pauseHidden=true
      log(('Pause hide %s paused=%s focus=%s live=%s'):format(state and 'driving' or 'parked',
        tostring(sim.isPaused),tostring(sim.isWindowForeground),tostring(sim.isLive)))
    end
    return
  end
  closeMain()
end

local function confirmMain(owner,source)
  owner.pauseHidden,owner.waitDraw=nil,nil
  log('Pause main confirmed '..source)
end

local function update(dt)
  local owner=state or queue
  if owner and owner.pauseHidden and not suspended() then
    if guard() then closeMain() return 0 end
    local ok,opened=pcall(ac.isWindowOpen,'main')
    if ok and opened==true then
      confirmMain(owner,'open')
    elseif (sim.isLive and car.physicsAvailable) or sim.isInMainMenu then
      -- update can precede windowMain. Allow one redraw, without ticking
      -- controls, launching a task or re-opening a user-closed window.
      if owner.waitDraw then
        log('Pause main not confirmed open='..tostring(ok and opened))
        closeMain()
      else owner.waitDraw=true end
      return 0
    end
  end
  if visible then
    local ok,pressed=pcall(Controls.press,hand,sim.isWindowForeground)
    if ok and pressed and queue and not state then cancelQueue() return end
    if ok and pressed and not editing and not guard() and not sim.isPaused and not sim.isInMainMenu then
      toggle()
      if not state then return end
    end
  end
  if queue and not state then advance(dt) return end
  if state and input and (suspended() or state.gamePause) then
    dt=pauseFrame(state,dt)
    if not dt then return 0 end
  end
  if hand.waiting then
    if not visible or not sim.isWindowForeground or available() or not track
      or ac.getCarID(0)~=track.carID or ac.getTrackFullID('-')~=track.layout then
      H.clear(hand) status='手动  /  Manual' return
    end
    local p=physical()
    local safe,why=clearStraight()
    local resume,caption=H.resume(hand,p,safe,dt,why)
    if resume then start(false,true)
    else status=caption or '手动驾驶' end
    return
  end
  if pending then
    local p=pending
    p.age=p.age+math.max(dt,0)
    if guard() or not sim.isWindowForeground or p.age>8 or p.id~=ac.getCarID(0)
      or p.kind~=sim.raceSessionType or p.layout~=ac.getTrackFullID('-') then
      release('已取消 / Cancelled')
    elseif p.brakeWait then
      if not visible or available(true) or car.speedMs>=.25 or car.gear<0 or car.gas>.04
          or not (dt>=0 and dt<.25) then release('已取消 / Cancelled') return end
      local centered=ac.getControllerSteerValue and math.abs(ac.getControllerSteerValue())<=.06
      p.quiet=car.brake<=.04 and centered and p.quiet+dt or 0
      status=car.brake>.04 and ('刹车 %.0f%% · %ds'):format(car.brake*100,math.ceil(8-p.age))
        or not centered and '请回正方向盘' or '校准中'
      if p.quiet>=.30 then pending=nil start(true) end
    elseif not sim.isInMainMenu and not sim.isPaused and sim.isLive and car.physicsAvailable then
      pending=nil
      beginDrive()
    end
    return
  end
  if not state then return end
  tick(dt)
  return dt
end
function script.update(dt)
  local ok,result=pcall(update,dt)
  if not ok then release(tostring(result))
  elseif result then dt=result end
  if not suspended() and not (state and state.gamePause) then
    pcall(Pedals.sample,history,dt,car.gas,car.brake,sim.isInMainMenu or not sim.isLive)
  end
  if recorder and not recorder.closed and not recorder.failed then
    if guard() then T.close(recorder,'ineligible')
    elseif input and state or recorder.manual then T.step(recorder,dt,state,car,sim,input,state and sectors) end
  end
  if shadow and state and input and dt>0 and not sim.isPaused then
    local sampled,why=pcall(Observer.sample,shadow,state,car,sim,input,dt)
    if not sampled then
      pcall(Observer.close,shadow,'error')
      shadow=nil
      pcall(ac.log,'AD40 observer stopped '..tostring(why))
    end
  end
end

local function clock(ms)
  if ms==0 then return '--:--.---' end
  return ('%d:%02d.%03d'):format(math.floor(ms/60000),math.floor(ms/1000)%60,ms%1000)
end

local function classic(dt)
  visible=true
  local active=state~=nil
  local d=state
  local inPit=car.isInPit or car.isInPitlane
  editing=false
  if not active and not pending and ui.combo then
    local labels={key='按键切换',seamless='无感交接',training='AI 训练'}
    ui.combo('接管方式',labels[hand.mode],function()
      for _,id in ipairs({'key','seamless','training'}) do
        if ui.selectable(labels[id],hand.mode==id) then
          H.clear(hand) hand.mode=id status='手动  /  Manual' pcall(persist)
        end
      end
    end)
  end
  if policy=='self' and not active and not pending and ui.combo then
    ui.combo('调校存档',tostring(slot),function()
      for i=1,9 do
        if ui.selectable(tostring(i),slot==i) then slot=i pcall(persist) end
      end
    end)
  end
  if hand.mode=='training' and not (d and (d.stopAfter or d.finishing)) then
    if not active and not pending and policy~='legacy' and ui.checkbox('冻结学习 / 固定对照',freeze) then freeze=not freeze end
    if not active and not pending and ui.inputText then
      goalText=ui.inputText('目标圈数 (0 不限)',goalText)
      editing=ui.itemActive and ui.itemActive() or false
      goalError=not goalText:match('^%d%d?%d?$')
      if goalError then ui.text('请输入 0 至 999 的整数')
      elseif tonumber(goalText)~=goal then
        goal=tonumber(goalText)
        pcall(persist)
      end
    elseif d then
      local mode=policy=='legacy' and 'P1' or track.freeze and '学习已冻结' or '学习中'
      ui.text(('训练 %d / %s    有效 %d  %s'):format(d.attempts,d.goal>0 and d.goal or '不限',valid-d.validStart,mode))
    end
    if ui.checkbox('接管时跑完本圈再收车',hand.finishLap) then hand.finishLap=not hand.finishLap pcall(persist) end
  end
  local bound,binding=pcall(Controls.binding)
  ui.text((hand.mode=='training' and '训练' or hand.mode=='seamless' and '无感' or '按键')..
    '  /  切换键  '..(bound and binding or '请用面板'))
  if not active and not pending and hand.mode=='key' and Controls.rebind then
    if ui.checkbox('修改切换键',rebind) then rebind=not rebind end
    if rebind then pcall(Controls.rebind) end
  end
  ui.textColored(active and (d.stopAfter and '本圈过线后收车' or status) or (guard() or status),
    active and rgbm(.28,.93,.73,1) or rgbm(.92,.81,.53,1))
  local label=hand.mode=='training' and (hand.finishLap and '接管 · 跑完本圈收车' or '接管 · 停稳回房') or '接管车辆  /  Manual'
  if ui.button(active and label or pending and '取消 / Cancel'
    or inPit and '继续练习  /  Pit exit' or '开启 AI驾驶  /  Drive',vec2(ui.availableSpaceX(),34)) then
    local ok,err=pcall(toggle)
    if not ok then release(tostring(err)) end
  end
  if not state and not pending and not hand.waiting and benchDB
      and ui.button('版本测试指标 · 30 圈 / Benchmark') then
    local ok,err=pcall(runBenchmark)
    if not ok then release(tostring(err)) end
    return
  end
  ui.separator()
  local info=policy=='legacy' and ('Target %.0f'):format((d and d.target or 0)*3.6) or policies[policy]
  if d and d.t.dash and input and state==d then
    Dash.draw(function(msg) ui.text(msg) end,car.speedKmh,car.gear)
  else ui.text(('%.0f km/h      %s      Gear %d'):format(car.speedKmh,info,car.gear)) end
  ui.text(('%s  TC %d/%d  ABS %d/%d  %s'):format(car.autoShift and 'AT' or 'MT',
    car.tractionControlMode or 0,car.tractionControlModes or 0,car.absMode or 0,car.absModes or 0,d and d.limit or ''))
  ui.progressBar(((d and d.steer or 0)+1)*.5,vec2(-1,17),('方向  %+.2f'):format(d and d.steer or 0))
  ui.progressBar(car.gas,vec2(-1,17),('油门  %.0f%%'):format(car.gas*100))
  ui.progressBar(car.brake,vec2(-1,17),('刹车  %.0f%%'):format(car.brake*100))
  ui.text(('Laps %d     Last %s     Best %s'):format(valid,clock(last),clock(best)))
  ui.text(('Error  %+.2f m        Slip  %.2f'):format(d and d.error or 0,d and d.slip or 0))
  if active then
    ui.text(shadow and (shadow.label..(shadow.closed and ' / log full' or '')) or '旁路记录关闭')
  elseif loaded and ui.checkbox('下次驾驶记录标定 / Observe',observe) then observe=not observe end
  if ui.checkbox('卡死时允许一次重置 / Rescue',rescueEnabled) then rescueEnabled=not rescueEnabled end
  if active and state and not state.finishing and not state.resetWait and ui.button('收车并回房 / Finish') then
    finish(false)
  end
  if active and state and hand.mode=='training' and ui.button('紧急手动 / Manual now') then release('Emergency manual') end
  if hand.waiting and ui.button('锁定手动 / Cancel return') then H.clear(hand) status='手动  /  Manual' end
  local report=bench and Bench.view(bench,nil)
  if report and (bench or not active) then
    ui.text('版本测试指标 · '..report.state)
    for k,v in report.rows:gmatch('([^|\n]+)|([^\n]+)') do ui.text(k..'   '..v) end
  end
  local ref=M.baseline(memory)
  local phase=({collecting='采样中',building='完善中',steady='稳定'})[M.phase(memory)]
  if policy=='self' then
    local b=d and d.t.dash
    if b then
      local m=b.model
      ui.text(('调校 %d · %s  样本 %d  误差 %.2f m/s²'):format(slot,b.store and '本地' or '仅本段',m.n,m.mae))
      ui.text(track.freeze and '固定对照' or b.last and '仪表学习中' or '采样暂停')
      ui.text(('本段前台 %d  后台 %d  力反馈 %d'):format(b.fg,b.bg,b.ffb.n))
    else ui.text('S 工程验证 · 仍用游戏寻路和保护') end
  else
    ui.text(('基准 %s %s   节奏 %.3f'):format(clock(ref and ref.ms or 0),phase or '',pace or .92))
  end
  ui.textWrapped('游戏暂停保留进度，关闭面板退出驾驶')
end
-- Responsive dashboard. Keep the old view for older CSP builds without
-- DirectWrite. The driver still owns all authority and action transitions.
local panel,view=pcall(require,'./panel')
local prefs={zoom=0}
local zoomStore
if ac.storage then
  local ok,storeUI=pcall(ac.storage,{zoom=0},'driver044:display:')
  if ok and storeUI then
    zoomStore=storeUI
    prefs.zoom=math.min(8,math.max(-6,tonumber(storeUI.zoom) or 0))
  end
end
local messages={
  ['Manual']='手动驾驶',['Parked in pits']='已停稳回房',['Emergency manual']='手动接管',
  ['Brake takeover']='制动接管',['Throttle takeover']='油门接管',['Physical takeover']='手动接管',
  ['Enter cockpit']='请进入座舱',['Offline solo only']='仅离线单车',['Release pedals']='请松开踏板',
  ['No player physics']='车辆不可用',['Session finished']='场次结束',['Session reset']='场次重置',
  ['Rejoin']='重返赛道',['Backing']='倒车脱困',['Arrest roll']='制动中',['Stopped']='已停车',
  ['Stop for first']='停车挂挡',['Start from cockpit']='请在前台启动',['Pit lane']='维修区',
  ['Select Hotlap or Practice']='请选择练习或热圈',['Missing AI route / fast_lane.ai']='缺少赛道路线',
  ['Stop in foreground']='请先在前台停车',['Car reset']='车辆已重置',
  ['回正方向盘并松踏板，或选按键模式']='回正方向并松踏板'
}
local function engineering(dt)
  if not station.api then station.api=require('./pitwall') end
  local E=station.api
  local parked=not state and not pending and not queue and not hand.waiting and car.speedMs<.05
    and not sim.isOnlineRace and sim.carsCount==1 and not sim.isReplayActive
  E.tick(station,parked,dt,station.tab)
  local remaining=state and hand.mode=='training' and state.goal>0 and state.goal-state.attempts or nil
  local v=E.live(station,sim,car,sectors or station.previous,remaining)
  v.previous=not state and v.times.best~=nil
  local reason=available(true) or testBlock(state or Q.continuing(queue))
  if not reason and not state then
    local first=selection[1] and Protocol.select(selection[1])
    if not visible then reason='请打开驾驶主窗'
    elseif pending or queue or hand.waiting then reason='等待交接'
    elseif not first then reason='尚未选择任务'
    elseif not benchDB then reason='测试存档不可用'
    elseif policy~='self' or not labKey() then reason='车辆或赛道信息不足'
    elseif #selection>1 and sim.raceSessionType~=ac.SessionType.Practice then reason='队列需单车练习'
    elseif (#selection>1 or ((first.paired or first.id=='A' or first.cold) and car.lapCount>0))
        and not (parked and car.isInPit and sim.raceSessionType==ac.SessionType.Practice) then reason='请先停稳回房'
    elseif car.gas>.1 or car.brake>.1 then reason='请松开踏板'
    elseif car.isInPit or car.isInPitlane then
      if car.gear<0 or car.speedMs>.5 then reason='请停车并挂空挡'
      elseif v.pit~='车位匹配' then reason='请复核出房路线' end
    end
  end
  if not reason and not state and not v.interfaces then reason='请核对 CSP 接口' end
  v.status=sim.isPaused and '游戏暂停' or state and 'AI 驾驶中'
    or reason and (messages[reason] or reason) or '基础检查通过'
  v.attention=not state and reason~=nil or sim.isPaused
  v.version,v.car,v.layout=Bench.version,ac.getCarID(0),ac.getTrackFullID('-')
  v.wear=bench and bench.wear.label or W.describe(sim,car,physics)
  v.archive=T.label(recorder)
  v.assists=('%s · TC %s · ABS %s'):format(car.autoShift and 'AT' or 'MT',
    tostring(car.tractionControlMode or '—'),tostring(car.absMode or '—'))
  if bench then v.progress=('%d / %d'):format(bench.n,bench.budget) end
  if view.engineer(v,station,prefs.zoom) then E.run(station) end
end
function script.windowEngineer(dt)
  if not panel or not ui.dwriteDrawTextClipped then ui.text('工程台需要新版 CSP') return end
  local ok,why=pcall(engineering,dt)
  if not ok and not station.warn then
    station.warn=true
    ac.log('AIDriver engineering: '..tostring(why))
  end
  if not ok then ui.text('工程台暂不可用，请检查 CSP') end
end

local function responsive()
  visible=true
  local d=state
  local b=d and d.t.dash
  local active=d~=nil
  local training=hand.mode=='training'
  local bound,binding=pcall(Controls.binding)
  local raw=active and (d.stopAfter and '本圈过线后收车' or status) or (guard() or status)
  if not active and (raw=='先点游戏窗口' or raw=='请切驾驶视角') then
    raw=testBlock() or '手动驾驶'
  end
  local caption=messages[raw] or raw:match('^(.-)%s+[/]%s+') or raw
  if caption=='手动' then caption='手动驾驶' end
  if caption=='驾驶中' then caption='AI 驾驶中' end
  local frozen=active and track.freeze or not active and freeze
  local learning=policy=='legacy' and 'P1 对照' or frozen and '已冻结' or '学习中'
  local speed,gear=('%.0f'):format(car.speedKmh),car.gear
  if b and input then
    Dash.draw(function(_,shownSpeed,shownGear)
      speed,gear=shownSpeed,tonumber(shownGear)
    end,car.speedKmh,car.gear)
    if not frozen then
      learning=b.last and (d.foreground and '标定中' or '后台标定') or
        b.reason=='camera' and '请切驾驶视角' or b.reason=='clock' and '等待时钟' or '采样暂停'
    end
  end
  if d and b and not frozen then
    if d.finishing or d.recovery or d.pit or d.mixed then learning='已暂停'
    elseif b.reason=='camera' then learning='请切驾驶视角'
    elseif d.trials and d.trials.stalled then learning='采样异常'
    elseif d.trials and d.trials.paused then learning='已暂停'
    elseif d.trials and not d.trials.disabled then learning=d.trials.stage
    else learning='仅标定' end
  end
  local ref=M.baseline(memory)
  local wheel
  if hand.mode=='seamless' and prefs.page=='more' and device then
    local ok,value=pcall(Controls.read,device)
    if ok then wheel=value end
  end
  local rawAxes
  if hand.mode=='seamless' and prefs.page=='more' and not wheel then
    local ok,value=pcall(Controls.inspect)
    if ok then rawAxes=value end
  end
  local label,allowed=W.describe(sim,car,physics)
  local plan=Q.summary(queue and queue.items or selection)
  local spec=Protocol.select(queue and queue.items[queue.pos] or selection[1])
  if queue then plan.pos=queue.pos end
  local manualLog=recorder and recorder.manual and not recorder.failed and not recorder.closed
  if active and recorder and recorder.failed and not d.finishing and not d.stopAfter and not d.recovery and not d.pit then caption='AI · 归档失败' end
  if bench and bench.wear.failed then caption='胎损变化 · 收车' end
  if not active and manualLog then caption='手动 · 录制中' end
  if (active or queue) and sim.isPaused then caption='已暂停 · 继续游戏恢复' end
  local vm={shadowEnabled=shadowEnabled,budget=spec.laps,spec=spec.name,plan=plan,modes=Protocol.modes,paired=spec.paired,recall=spec.recall,loadOnly=spec.loadOnly,
    between=queue~=nil and not active,
    wearLabel=label,canLock=allowed,lockWear=lockWear,archiveLabel=T.label(recorder),manualLog=manualLog,
    grip=d and d.tyres,gripLabel=d and d.tyres and Tyres.label(d.tyres),
    axles=d and d.axles,benchmark=bench and Bench.view(bench,nil),
    previousTest=past[pastIndex],recent=past,recentIndex=pastIndex,
    testBlock=not active and not pending and testBlock() or nil,
    testVersion=Bench.version,carName=ac.getCarID(0),layoutName=ac.getTrackFullID('-'),testing=bench~=nil,canTest=benchDB~=nil,
    rawAxes=rawAxes,wheel=wheel,wheelAngle=car.steer,history=history,timed=d and (d.firstLine or d.lastCross)~=nil,
    splits=Sectors.view(sectors),active=active,pending=pending~=nil,waiting=hand.waiting,training=training,mode=hand.mode,policy=policy,
    slot=slot,goal=active and d.goal or goal,goalText=goalText,invalid=goalError,freeze=freeze,frozen=frozen,
    after=hand.finishLap,attempts=d and d.attempts or 0,valid=training and d and valid-d.validStart or valid,
    learning=learning,finishing=d and d.finishing,reset=d and d.resetWait,stopAfter=d and d.stopAfter,
    pit=d and d.pit,recovery=d and d.recovery,inPit=car.isInPit or car.isInPitlane,
    status=caption,binding=bound and binding or '面板',rebind=rebind,bind=function() pcall(Controls.rebind) end,
    speed=speed,gear=gear,gas=car.gas,brake=car.brake,steer=d and d.steer or 0,last=clock(last),best=clock(best),
    assists=('%s     TC  %d/%d     ABS  %d/%d'):format(car.autoShift and 'AT' or 'MT',
      car.tractionControlMode or 0,car.tractionControlModes or 0,car.absMode or 0,car.absModes or 0),
    error=d and d.error or 0,slip=d and d.slip or 0,limit=d and d.limit,target=('%.0f'):format((d and d.target or 0)*3.6),
    shadow=shadow and (shadow.label..(shadow.closed and ' / log full' or '')),rescue=rescueEnabled,
    fgFit=b and b.fg,bgFit=b and b.bg,wheelFit=b and b.ffb.n,wheelStatus=b and b.ffb.status,
    wheelLocal=b and b.wheel~=nil,wheelEstimate=b and b.ffb.estimate,
    samples=b and b.model.n,mae=b and b.model.mae,localStore=b and b.store~=nil,
    ref=clock(ref and ref.ms or 0),pace=('%.3f'):format(pace or .92)}
  if loaded then vm.observe=observe end
  local out=view.draw(vm,prefs)
  if out.engineer then
    if not pcall(ac.setWindowOpen,'engineer',true) then status='请从侧栏打开工程台' end
  end
  editing=out.editing or false
  if out.recentIndex and past[out.recentIndex] then pastIndex=out.recentIndex end
  if out.zoom then
    prefs.zoom=out.zoom
    if zoomStore then pcall(function() zoomStore.zoom=out.zoom end) end
  end
  if not active and not pending then
    if out.mode and out.mode~=hand.mode then
      device=nil
      H.clear(hand) hand.mode=out.mode status='手动  /  Manual' rebind=false pcall(persist)
    end
    if out.slot then slot=out.slot pcall(persist) end
    if out.freeze~=nil then freeze=out.freeze end
    if out.rebind~=nil then rebind=out.rebind end
    if out.observe~=nil then observe=out.observe end
    if out.goal then
      goalText=out.goal
      goalError=not goalText:match('^%d%d?%d?$')
      if not goalError and tonumber(goalText)~=goal then goal=tonumber(goalText) pcall(persist) end
    end
  end
  if out.cancel and queue and active then cancelQueue() end
  if out.after~=nil then hand.finishLap=out.after pcall(persist) end
  if out.rescue~=nil then rescueEnabled=out.rescue end
  if not active and not pending then
    if queue then
      if out.cancel then cancelQueue() end
      return
    end
    if out.standard then
      selection=Q.standard()
    elseif out.task then
      Q.toggle(selection,out.task)
    elseif out.preset then
      selection=out.preset
    end
    if out.standard or out.task or out.preset then status='手动驾驶' end
    if out.shadowEnabled~=nil then shadowEnabled=out.shadowEnabled end
    if out.lockWear~=nil then lockWear=out.lockWear end
    if out.manualLog then
      if manualLog then T.close(recorder,'manual stop')
      elseif available(true) then status=available(true)
      else
        recorder=T.begin(ac.getCarID(0),ac.getTrackFullID('-'),'version='..Bench.version..'\nmode=manual')
        if recorder.failed then status='归档失败' end
      end
    end
  end
  if out.act=='benchmark' then
    local ok,err=pcall(beginSelection)
    if not ok then release(tostring(err)) end
  elseif out.act=='toggle' then
    local ok,err=pcall(toggle)
    if not ok then release(tostring(err)) end
  elseif out.act=='finish' and d and not d.finishing and not d.resetWait then finish(false)
  elseif out.act=='manual' and d and training then release('Emergency manual')
  elseif out.act=='lock' and hand.waiting then H.clear(hand) status='手动  /  Manual' end
end

function script.windowMain(dt)
  local owner=state or queue
  if owner and owner.pauseHidden and not suspended() then confirmMain(owner,'draw') end
  if panel and ui.dwriteDrawTextClipped and ui.invisibleButton and ui.childWindow then
    local ok,err=pcall(responsive)
    if ok then return end
    panel=false
    ac.log('AIDriver display fallback: '..tostring(err))
    -- Avoid duplicate input, sampling or a second click in this frame.
    return
  end
  if queue and not state then cancelQueue() end
  classic(dt)
end
log('Ready 0.7.7')
