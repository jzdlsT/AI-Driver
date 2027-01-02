-- Render the real Lua view to a command list without attaching to a game.
package.path='./AIDriver/?.lua;'..package.path
local width,height,w,h,origin,cur,click,font,dump,hits,labels,usedWidth,typed
local function noop() end
function vec2(x,y) return {x=x,y=y} end
function rgbm(r,g,b,a) return ('%02x%02x%02x'):format(math.floor(r*255+.5),math.floor(g*255+.5),math.floor(b*255+.5)) end
local function openFrame(x,y,action,file,newText)
  width,height,w,h,cur,origin=x,y,x,y,vec2(0,0),vec2(0,0)
  click,font,hits,labels,typed=action,nil,{},{},newText
  if file and not (arg and arg[1]=='check') then
    dump=assert(io.open('../build/ai/ui-'..file..'.tsv','w'))
    dump:write(x,'\t',y,'\n')
  end
end
local function closeFrame()
  assert(not font,'unbalanced text stack')
  if dump then dump:close() dump=nil end
end
local function draw(kind,x,y,a,b,color,extra)
  assert(x>=-.001 and x+a<=w+.01 and a>=0 and b>=0,kind..' overflows '..x..'+'..a..' @'..w)
  if origin.x==0 and origin.y==0 then assert(y+b<=height+.1,'header overflow') end
  if dump then
    dump:write(table.concat({kind,x+origin.x,y+origin.y,a,b,color,extra or ''},'\t'),'\n')
  end
end
ui={Font={Title=1},StyleColor={},StyleVar={},WindowFlags={ThinScrollbar=1},
  getCursor=function() return cur end,setCursor=function(v) cur=v end,
  availableSpaceX=function() return w-cur.x end, availableSpaceY=function() return h-cur.y end,
  pushDWriteFont=function(name) assert(not font) font=name end,popDWriteFont=function() font=nil end,
  measureDWriteText=function(s,size)
    local n=0
    for _,c in utf8.codes(s) do n=n+(c>255 and 1 or c==32 and .31 or .59) end
    return vec2(n*size,size*1.25)
  end,
  dwriteDrawTextClipped=function(s,size,a,b,align,vertical,wrap,c)
    assert(font and size>=13) labels[s]=true
    draw('text',a.x,a.y,b.x-a.x,b.y-a.y,c,table.concat({size,align,font,s},'\t'))
  end,
  drawLine=function(a,b,c,t)
    assert(b.x>=a.x and t>0)
    draw('line',a.x,math.min(a.y,b.y),b.x-a.x,math.abs(a.y-b.y),c,b.y>a.y and 1 or -1)
  end,
  drawRectFilled=function(a,b,c,r) draw('rect',a.x,a.y,b.x-a.x,b.y-a.y,c,r) end,
  drawCircleFilled=function(a,r,c) draw('dot',a.x-r,a.y-r,2*r,2*r,c) end,
  invisibleButton=function(id,size)
    assert(not hits[id],id)
    local x,y=origin.x+cur.x,origin.y+cur.y
    assert(cur.x>=0 and cur.x+size.x<=w+.001 and size.y>=24,id)
    for k,v in pairs(hits) do
      assert(x>=v.right-.01 or x+size.x<=v.left+.01 or y>=v.bottom-.01 or y+size.y<=v.top+.01,k..' overlaps '..id)
    end
    hits[id]={left=x,right=x+size.x,top=y,bottom=y+size.y}
    return id=='##ad_'..tostring(click)
  end,
  childWindow=function(id,size,border,flags,body)
    local before=cur
    assert(before.x+size.x<=width+.01 and before.y+size.y<=height+.01)
    origin,w,h,cur=before,size.x,size.y,vec2(0,0)
    body()
    origin,w,h,cur=vec2(0,0),width,height,before
  end,
  inputText=function(id,t)
    draw('rect',cur.x,cur.y,usedWidth,33,'2d3b4b',5)
    draw('text',cur.x+6,cur.y,usedWidth-10,33,'f3f7fc','19\t-1\tSegoe UI;Weight=Bold\t'..t)
    return typed or t
  end,
  setNextItemWidth=function(v) usedWidth=v end,textLineHeight=function() return 22 end,
  itemActive=noop,itemHovered=noop,dummy=noop,pushFont=noop,popFont=noop,
  pushStyleVar=noop,popStyleVar=noop,pushStyleColor=noop,popStyleColor=noop}
local panel=require('./panel')
local v={canTest=true,active=false,pending=false,waiting=false,training=true,mode='training',policy='self',slot=1,
  goal=15,goalText='15',freeze=false,after=true,attempts=8,valid=8,learning='标定中',
  inPit=true,status='手动驾驶',binding='J',speed='0',gear=0,gas=0,brake=0,steer=0,
  last='--:--.---',best='--:--.---',assists='MT     TC  3/12     ABS  3/8',
  error=.03,slip=.27,observe=true,rescue=true,path='3',margin='0.45 m',ref='2:09.265',pace='1.040'}
local function frame(x,y,z,page,action,file)
  openFrame(x,y,action,file)
  local ans=panel.draw(v,{zoom=z,page=page,running=v.active,pending=v.pending})
  closeFrame()
  local button=assert(hits[v.active and '##ad_manual' or page=='benchmark' and '##ad_bench_start' or page=='history' and '##ad_to_test' or '##ad_start'])
  assert(button.bottom<=height and button.top>=0)
  return ans
end
local sampleWall={status='单车练习',car='GT',layout='Track',track=true,patch='0.2.11',version='0.7.5.2',
    times={rows={{pb=36300,last=36992,loss=692},{pb=31989,last=31989,loss=0}},best=68981,ideal=68289},
    corners={{temp=80,psi=26},{temp=82,psi=26},{temp=87,psi=26},{temp=89,psi=27}},
    fuel={litres=32,per=2.4,laps=13.3,margin=-3},parked=true,scan={n=35,good=34,checked=52,total=52,unknown=0,changed={},
    bad={{key='test/route',main='格式',pit='通过'}}}}
for _,size in ipairs({{256,222},{332,506},{510,730},{760,328}}) do
  for _,zoom in ipairs({-6,0,8}) do
    for tab=1,4 do
      openFrame(size[1],size[2],tab==4 and 'scan' or nil)
      local request=panel.engineer(sampleWall,{tab=tab},zoom)
      assert((not not request)==(tab==4))
      assert(not hits['##ad_start'] and not hits['##ad_manual'])
      closeFrame()
    end
  end
end
local function grid()
  for _,sz in ipairs({{276,238},{300,370},{344,490},{366,518},{520,700},{603,340},{604,238},{604,340},{720,390},{970,520}}) do
    for _,z in ipairs({-6,0,8}) do
      for _,page in ipairs({'main','more','slot','policy','benchmark','history'}) do frame(sz[1],sz[2],z,page) end
    end
  end
end
v.carName,v.layoutName,v.testVersion='Abarth 500','Zandvoort','0.7.1'
v.previousTest={title='lab051:abarth500:ks_zandvoort:SM',state='中断',rows='计时尝试|9 / 30\n有效最快|2:02.748'}
grid()
local queueModel=require('./test_queue')
v.modes=require('./protocol').modes
v.plan=queueModel.summary({1,2,3,4,5,6})
grid()
local short=frame(276,238,8,'benchmark','resume_short').preset
local rest=frame(276,238,8,'benchmark','resume_all').preset
assert(queueModel.summary(short).order=='B1 → R' and queueModel.summary(short).total==20)
assert(queueModel.summary(rest).order=='B1 → B2 → C → C30 → A0 → R' and queueModel.summary(rest).total==110)
assert(frame(276,238,8,'benchmark','task6').task==6)
assert(hits['##ad_task6'].bottom-hits['##ad_task6'].top>=44)
v.plan=nil
frame(362,516,0,'benchmark',nil,'prepare')
assert(not labels['2:02.748'] and labels['测试准备'])
frame(362,516,0,'history',nil,'history')
assert(labels['2:02.748'] and not labels['开始测试 · 30 圈'])
assert(labels['展开详细指标  ＋'] and labels['未记录'])
assert(frame(362,516,0,'history','metrics').menu=='metrics')
frame(362,516,0,'main',nil,'ready')
assert(frame(362,516,0,'main','mode_key').mode=='key')
assert(frame(362,516,0,'slot','slot_9').slot==9)
assert(not hits['##ad_policy'] and not labels['驾驶策略'])
assert(frame(362,516,0,'main','larger').zoom==2)
assert(frame(362,516,0,'main','freeze').freeze==true)
assert(frame(362,516,0,'main','start').act=='toggle')
v.active,v.inPit,v.status,v.samples,v.mae,v.localStore=true,false,'AI 驾驶中',824,.52,true
v.speed,v.gear,v.gas,v.steer,v.last,v.best='148',3,.84,-.18,'2:08.456','2:07.093'
local Trace=require('./pedal_trace')
v.timed,v.history=true,Trace.new()
for i=1,120 do
  Trace.sample(v.history,.042,math.min(1,math.max(0,(32-i)/8,(i-78)/50)),math.max(0,math.min(.74,(i-32)/12,(75-i)/46)))
end
v.splits={live=true,delta=-63,rows={
  {ms=53456,delta=-120,shade='purple',done=true},{ms=65115,delta=58,shade='yellow',current=true}}}
grid()
frame(362,516,0,'main',nil,'run')
assert(labels.S1 and labels.S2 and labels['-0.063'] and labels['+0.058'])
assert(labels['第 9 / 15 圈'])
v.splits.rows[3]={ms=32085,delta=-108,shade='green'}
grid()
frame(730,382,0,'main',nil,'wide')
frame(304,345,0,'main',nil,'mini')
frame(455,626,2,'main',nil,'large')
assert(frame(276,238,8,'main','manual').act=='manual')
assert(frame(362,516,0,'more','stop').act=='finish')
assert(frame(730,382,0,'main','finish').act=='toggle')
v.testing=true
v.benchmark={title='lab051:current:test_track:SM',state='进行中',rows='计时尝试|2 / 30\n有效最快|2:20.001'}
for _,page in ipairs({'benchmark','history'}) do
  assert(frame(276,238,8,page,'manual').act=='manual')
  assert(labels[page=='history' and '2:02.748' or '2:20.001'])
  assert(not labels[page=='history' and '2:20.001' or '2:02.748'])
end
v.testing=false
v.finishing=true
assert(frame(276,238,8,'more','manual').act=='manual' and not hits['##ad_finish'])
print('540 size, state and zoom combinations passed')

-- Exercise the real UI adapter, authority transitions and persisted settings.
local game={isOnlineRace=false,carsCount=1,raceSessionType=4,trackLengthM=628.3,isWindowForeground=true,
  isLive=true,roadGrip=1,rainWetness=0,rainIntensity=0,roadTemperature=34}
local car={physicsAvailable=true,gear=1,gas=0,brake=0,wheelsOutside=0,splinePosition=0,
  speedMs=0,speedKmh=0,steer=0,lapCount=0,autoShift=true,autoClutch=true}
car.wheels={[0]={},[1]={},[2]={},[3]={}}
local saved,logs,onSession,onJump={},{},nil,nil
ac={getSim=function() return game end,getCar=function() return car end,SessionType={Hotlap=4,Practice=1},
  onRelease=noop,onCarJumped=function(_,cb) onJump=cb end,onSessionStart=function(cb) onSession=cb end,log=function(msg) logs[#logs+1]=msg end,
  getCarID=function() return 'abarth500' end,getTrackFullID=function() return 'fixture' end,
  getTyresName=function() return 'M' end,hasTrackSpline=function() return true end,
  trackProgressToWorldCoordinate=function(s) return {x=100*math.cos(s*math.pi*2),z=100*math.sin(s*math.pi*2)} end,
  getTrackAISplineSides=function() return {x=6,y=6} end,overrideCarControls=function() return {} end,
  storage=function(layout,key)
    if layout.mode then layout.pilot043='rollout' layout.mode='training' layout.goal=15 layout.finishLap=true end
    saved[key]=saved[key] or layout
    return saved[key]
  end}
ui.button=function() error('unexpected classic view') end
script={}
dofile('AIDriver/AIDriver.lua')
local function interact(id,value)
  openFrame(362,516,id,nil,value)
  script.windowMain()
  closeFrame()
  assert(not table.concat(logs,' '):find('display fallback'),table.concat(logs,' '))
end
local popped
ac.setWindowOpen=function(id,active) popped=active and id end
interact('tab_engineer')
assert(popped=='engineer')
local function engineering(tab)
  openFrame(324,418,'engineering'..tab)
  script.windowEngineer(.016)
  closeFrame()
  assert(not table.concat(logs,' '):find('AIDriver engineering:'),table.concat(logs,' '):sub(-260))
end
for i=1,4 do engineering(i) end
engineering(1)
interact(nil,'12')
assert(labels['冻结学习'] and saved['driver040p1:preferences:'].goal==12)
interact('larger')
assert(saved['driver044:display:'].zoom==2)
interact('start')
interact()
assert(labels['紧急手动'] and labels['跑完本圈收车'],table.concat(logs,' '))
assert(table.concat(logs,' '):find('policy=self trainingGoal=12',1,true))
engineering(2)
engineering(3)
interact('finish')
interact()
assert(labels['本圈过线后收车'] and labels['紧急手动'])
interact('manual')
interact()
assert(labels['手动接管'] and labels['冻结学习'])
print('UI adapter training, zoom, lap finish and emergency handover passed')

interact(nil,'1000')
interact('start')
assert(labels['请输入 0–999'])
interact(nil,'0')
assert(saved['driver040p1:preferences:'].goal==0)
interact('mode_key')
interact('more')
interact()
assert(labels['修改切换键'])
interact('more')
interact('start')
interact('manual')
interact()
assert(labels['手动驾驶'] and labels['接管方式'])
print('Invalid input, unlimited laps, key mode and manual handover passed')

local axes={[0]=.5,[2]=0,[5]=0}
ac.INIConfig={controlsConfig=function() return {get=function(_,s,k)
  if k=='INPUT_METHOD' then return 'WHEEL' end
  if s=='CONTROLLERS' then return 'Wheel' end
  if k=='JOY' then return 0 end
  return ({STEER=0,THROTTLE=2,BRAKES=5})[s]
end} end}
ac.getJoystickCount=function() return 2 end
ac.getJoystickName=function(i) return i==1 and 'Wheel' or 'Other' end
ac.getJoystickInstanceGUID=function(i) return i==1 and 'fixture' or 'other' end
ac.getControllerSteerValue=function() return 0 end
ac.getJoystickAxisValue=function(i,k) assert(i==1) return axes[k] end
interact('mode_seamless')
interact('more')
interact()
assert(labels['方向原始值'] and labels['0.500'] and labels['0.000'])
interact('more')
car.brake=1
interact('start')
script.update(.05)
interact()
assert(labels['取消启动'])
car.gas=.1
script.update(.05)
interact()
assert(labels['开启 AI 驾驶'])
car.gas=0
interact('start')
for i=1,81 do script.update(.1) end
interact()
assert(labels['开启 AI 驾驶'])
interact('start')
for i=1,10 do script.update(.05) end
car.brake=0
for i=1,5 do script.update(.05) end
interact()
assert(labels['取消启动'])
script.update(.05)
interact()
assert(labels['手动接管'],table.concat(logs,' '):sub(-350))
interact('more')
interact()
assert(labels['实体方向轴'] and labels['游戏方向盘'])
print('PASS seamless stationary brake hold, cancellation, timeout, device remap and neutral arm')

interact('manual')
interact('lock')
interact()
assert(labels['测试'])
interact('tab_benchmark')
interact()
assert(labels['一键测试 · 60 圈'] and labels['A → B1 → R'])
interact('learn')
interact()
assert(labels['开始测试 · 40 圈'])
interact('task1')
interact()
assert(labels['请勾选测试任务'] and not hits['##ad_bench_start'])
interact('task2')
interact()
assert(labels['开始测试 · 10 圈'])
interact('bench_start')
interact()
assert(saved['benchmark1:last:'].serial==0 and labels['需同条件 A 组'])
interact('preset3')
interact('task1')
interact()
assert(labels['开始测试 · 40 圈'])
game.isOnlineRace=true
interact('bench_start')
game.isOnlineRace=false
interact()
assert(labels['开始测试 · 40 圈'])
local pref=saved['driver040p1:preferences:']
local last=saved['benchmark1:last:']
assert(last.serial==0)
car.brake=1
interact('bench_start')
interact()
assert(last.serial==0 and labels['开始测试 · 40 圈'])
car.brake=0
ac.CameraMode={Cockpit=0,Car=1,Drivable=2,Track=3,Free=6}
game.cameraMode,game.focusedCar=ac.CameraMode.Drivable,0
game.isWindowForeground=false
interact('bench_start')
interact()
assert(last.serial==0 and labels['点击游戏窗口后再开始'] and not hits['##ad_bench_start'])
game.isWindowForeground=true
for _,mode in ipairs({1,3,6,9}) do
  game.cameraMode=mode
  interact('bench_start')
  interact()
  assert(last.serial==0 and labels['切到座舱或跟车视角'] and not hits['##ad_bench_start'])
end
game.cameraMode,game.focusedCar=ac.CameraMode.Drivable,-1
interact('bench_start')
assert(last.serial==0 and not hits['##ad_bench_start'])
game.focusedCar=0
interact()
assert(labels['开始测试 · 40 圈'] and not labels['请切驾驶视角'])
game.isReplayActive=true
interact('bench_start')
game.isReplayActive=false
assert(last.serial==0)
interact('bench_start')
interact()
assert(last.serial==1 and labels['紧急手动'] and labels['计时尝试'],table.concat(logs,' '):sub(-360))
assert(pref.mode=='seamless' and pref.goal==0)
assert(table.concat(logs,' '):find('policy=self trainingGoal=40',1,true))
interact('manual')
interact()
assert(last.state=='中断' and labels['无感交接'] and pref.goal==0)
interact('tab_benchmark')
interact()
assert(labels['测试准备'] and not labels['上次 · 中断'] and not labels['计时尝试'])
interact('tab_history')
interact()
assert(labels['上次 · 中断'] and not labels['开始测试 · 40 圈'])
interact('to_test')
interact()
assert(labels['开始测试 · 40 圈'] and not labels['计时尝试'])
-- CSP's native dropdown shouldn't be involved, even if present.
ui.combo=function() error('tiny native control') end
interact('lines')
interact()
assert(labels['开始 2 项 · 20 圈'] and labels['复测需已有同条件 A 快照'])
interact('learn')
interact()
assert(labels['开始测试 · 40 圈'])
interact('preset1')
interact()
assert(labels['开始 3 项 · 60 圈'] and labels['复测使用本轮 A 快照'])
interact('preset2')
interact()
assert(labels['开始 7 项 · 150 圈'])
interact('bench_start')
interact()
assert(last.serial==1 and labels['请选离线单车练习'])
interact('preset3')
interact('task5')
interact()
assert(labels['开始测试 · 30 圈'] and last.serial==1)
interact('tab_history')
interact('recent')
interact()
assert(hits['##ad_recent1'])
interact('recent1')
print('PASS multi-select, one task, all tasks, presets, empty selection and history')

-- Exercise the real UI, protocol snapshot, report and session callbacks.
-- Stub pit geometry, archive transport and lap timing, no simulated driving.
local timer=0
os.preciseClock=function() return timer end
local Pit=require('./pit_exit')
Pit.decode=function() return {} end
Pit.begin=function() return {} end
io.load=function() return '' end
ac.FolderID={CurrentTrackLayout=1}
ac.getFolder=function() return 'fixture' end
local T=require('./telemetry')
local B=require('./benchmark')
local D=require('./driver')
local prep,new=B.prepare,D.new
local ctrl
ac.overrideCarControls=function() ctrl={} return ctrl end
local report,driver,restarts,enters,closed=nil,nil,0,0,0
B.prepare=function(b,...) report=b return prep(b,...) end
D.new=function(...) driver=new(...) return driver end
T.begin=function(_,_,meta) assert(meta:find('queue=')) return {} end
T.note=function() end
T.label=function() return 'fixture' end
T.step=function() end
T.close=function(t)
  if t and not t.failed and not t.closed then t.closed=true closed=closed+1 end
end
ac.tryToRestartSession=function()
  restarts=restarts+1
  error('must stay in the same practice')
end
ac.tryToStart=function()
  enters=enters+1
  game.isInMainMenu=false
  return true
end
game.raceSessionType,game.tyreConsumptionRate=1,0
car.isInPit,car.position,car.look=true,{x=1,y=0,z=1},{x=1,z=0}
local function complete(offset)
  local done=report.n
  if report.spec.cold and done==0 then
    assert(report.explore and report.explore.adaptive==(report.spec.candidate==true))
    assert(report.dash.model.n==0)
    report.dash.model.n=20
  elseif report.spec.id=='A' then
    assert(not report.explore.adaptive)
    report.dash.model.n=20
    local c=report.practice.cells[0]
    c.base,c.value,c.visits,c.pending=1.25,1.65,2,true
  elseif report.spec.recall then
    assert(driver.recalled and not driver.trials and not driver.recalled.ready)
    local c=driver.recalled.practice.cells[0]
    assert(c.base==1.25 and c.value==1.25 and not c.pending and report.restored==1)
    report.recallSeconds,report.gainSeconds=95,70
  end
  for i=done+1,report.budget do B.lap(report,i,110000+i+(offset or 0),true,false,report.dash.model,true) end
  driver.finishing=true
  car.lapCount=car.lapCount+report.budget-done+(done==0 and 1 or 0)
  driver.parkingBrake=.55
  ctrl.brake=0 -- host may already have cleared the override when release runs
  script.update(.05)
  interact()
end
local function advance()
  local before=last.serial
  for k=1,40 do
    timer=timer+.1
    script.update(game.isInMainMenu and 0 or .1)
    if before~=last.serial then return end -- hand off to simulated lap fixture
  end
end
interact('to_test')
interact('preset1')
interact('bench_start')
interact()
assert(report and report.spec.id=='A' and labels['队列 1 / 3'],table.concat(logs,' '):sub(-240))
for i,id in ipairs({'A','B1','B2'}) do
  assert(report.spec.id==id and report.n==0,id..' '..table.concat(logs,' '):sub(-260))
  assert(driver.lap==car.lapCount and not driver.lastCross and driver.attempts==0)
  assert(car.lapCount==({0,41,52})[i])
  if i>1 then assert(report.seed=='2' and report.dash.model.n==20) end
  complete()
  assert(last.state=='完成' and closed==i,last.state..' close '..closed..' '..table.concat(logs,' '):sub(-210))
  if i<3 then
    assert(hits['##ad_cancel_queue'])
    car.brake=.550000012
    timer=timer+.014
    script.update(.014)
    timer=timer+.014
    script.update(.014)
    car.brake=0
    game.isInMainMenu=i==1
    game.isWindowForeground=false
    advance()
    assert(restarts==0 and last.serial==i+2 and driver.foreground==false)
    game.isWindowForeground=true
    assert(enters==1)
  end
end
advance()
assert(restarts==0 and enters==1 and car.lapCount==63 and last.serial==4 and report.pairsClean==5)
assert(#B.history(last)==4)
local function again()
  interact('tab_benchmark')
  interact('preset1')
  interact('bench_start')
  interact()
  assert(labels['队列 1 / 3'])
end
again()
complete()
interact('cancel_queue')
advance()
assert(restarts==0 and last.serial==5)
again()
interact('cancel_rest')
complete()
advance()
assert(restarts==0 and last.serial==6)
again()
interact('manual')
advance()
assert(restarts==0 and last.serial==7 and last.state=='中断')
again()
complete()
game.roadTemperature=31
advance()
interact()
assert(last.serial==8 and restarts==0 and labels['需同条件 A 组'])
interact('tab_benchmark')
interact()
assert(labels['开始 2 项 · 20 圈'] and labels['B1 → B2'])
game.roadTemperature=34
again()
complete()
script.windowHidden()
advance()
assert(last.serial==9 and restarts==0)
again()
complete()
onSession(0,true)
advance()
interact()
assert(labels['场次已切换'] and last.serial==10)
again()
complete()
car.brake=.55
advance()
interact()
assert(labels['刹车未释放'] and last.serial==11)
assert(#B.history(last)==7)
print('PASS adapter A -> B1 -> B2, history, foreground, two cancel paths, manual and changed conditions')

car.brake=0
again()
complete()
script.update(.01)
car.brake=.1
advance()
interact()
assert(labels['刹车介入'] and last.serial==12)
car.brake=0
-- A real all-task UI selection must not depend on restart support.
ac.tryToRestartSession=nil
interact('tab_benchmark')
interact('preset2')
interact('bench_start')
local baseline=car.lapCount
game.isWindowForeground=false
for i,id in ipairs({'A','B1','B2','C','C30','A0','R'}) do
  if i>1 then assert(driver.foreground==false) end
  assert(report.spec.id==id and report.n==0 and driver.lap==baseline,id..' '..table.concat(logs,' '):sub(-200))
  assert(driver.attempts==0 and not driver.lastCross)
  local clock=require('./lap_clock')
  local stub={lap=baseline,progress=850}
  assert(not select(2,clock.finish(stub,baseline+1,1000)))
  stub.lap,stub.lastCross,stub.progress=baseline+1,850,1850
  assert(select(3,clock.finish(stub,baseline+2,1000)))
  baseline=baseline+report.budget+1
  complete()
  if i<7 then
    local orig=car.position.x
    car.speedMs=.0977
    script.update(.012)
    timer=timer+.039
    car.speedMs,car.position.x=.5150,orig+.0001
    script.update(.039)
    interact()
    assert(labels['等待车身停稳'] and last.serial==12+i)
    car.speedMs,car.position.x=0,orig
  end
  advance()
end
assert(last.serial==19 and last.state=='完成' and car.lapCount==baseline and restarts==0)
game.isWindowForeground=true
print('PASS all seven tasks in background, 150 synthetic attempts plus 7 outlaps, cumulative lap count and no restart')

-- One press, real queue and release callbacks, synthetic times. Replay both
-- observed handoffs, including the last one from B1 to R.
interact('tab_benchmark')
interact('standard')
interact()
assert(labels['一键测试 · 60 圈'])
local archived=closed
interact('bench_start')
for i,id in ipairs({'A','B1','R'}) do
  assert(last.serial==19+i and report.spec.id==id and report.n==0,id..' '..table.concat(logs,' '):sub(-215))
  assert(driver.attempts==0 and not driver.lastCross and driver.lap==baseline)
  if i==2 or i==3 then assert(report.seed=='20') end
  baseline=baseline+report.budget+1
  complete()
  if i<3 then
    car.brake=.55 -- residual braking already present at suspension
    game.isPaused,game.isLive,game.isInMainMenu=true,false,true
    local calls=enters
    for k=1,4 do timer=timer+60 script.update(0) end
    assert(enters==calls and last.serial==19+i)
    game.isPaused,game.isLive,game.isInMainMenu=false,true,false
    car.brake=.55
    timer=timer+.014
    script.update(.014)
    car.brake,car.speedMs=0,.157
    timer=timer+.016
    script.update(.016)
    interact()
    assert(labels['等待车身停稳'] and last.serial==19+i)
    car.speedMs=0
    advance()
  end
end
advance()
assert(report.retention=='达标' and report.vsB==0 and report.vsA==-35)
assert(closed==archived+3 and last.serial==22 and last.state=='完成' and car.lapCount==baseline and restarts==0)
print('PASS one-click A B1 R, 60 attempts, 3 archives, 14 ms brake and 16 ms pit speed replay')
interact('tab_benchmark')
interact('bench_start')
complete()
local x=car.position.x
car.position.x=x+.16
advance()
car.position.x=x
interact('tab_benchmark')
interact()
assert(labels['开始 2 项 · 20 圈'] and labels['B1 → R'] and last.serial==23)
print('PASS real displacement cancels, only unstarted tasks preselected, no silent restart')

-- Replay a pause after eight completed laps, while braking on the ninth.
-- Use the real script.update, controller and report, a flat fixture track
-- and synthetic host clocks. No new controls or storage should be opened.
again()
local serial,oldClosed,oldInput,oldDriver=last.serial,closed,ctrl,driver
report.dash.model.n=20
for j=1,8 do B.lap(report,j,140000-j*1000,true,false,report.dash.model,true) end
driver.pit,driver.dirty,driver.attempts=nil,false,8
car.isInPit,car.lapCount,car.timestamp=false,9,1300738.64
driver.lap,driver.brake,driver.gas=9,.2787,0
ctrl.brake,ctrl.gas,ctrl.steer=.2787,0,-.0277
car.speedKmh,car.speedMs,car.gear,car.rpm=201.29,201.29/3.6,4,8078
car.splinePosition=.697
local a=car.splinePosition*math.pi*2
car.position={x=100*math.cos(a),y=0,z=100*math.sin(a)}
car.look={x=-math.sin(a),z=math.cos(a)}
car.acceleration={x=0}
for i=0,3 do car.wheels[i]={load=3000,ndSlip=.3,surfaceGrip=1,slipRatio=0} end
report.lastStamp=car.timestamp
local function pause()
  local elapsed=driver.time
  game.isPaused,game.isLive=true,false
  for _,dt in ipairs({0,.016,5,90}) do script.update(dt) end
  interact()
  assert(labels['已暂停 · 继续游戏恢复'] and driver.time==elapsed,table.concat(logs,' '):sub(-220))
  assert(report.result=='进行中' and oldClosed==closed and ctrl==oldInput and driver==oldDriver)
  assert(report.n==8 and driver.attempts==8 and last.serial==serial)
end
pause()
assert(ctrl.brake==.2787 and ctrl.steer==-.0277 and ctrl.gas==0)
game.isPaused=false
script.update(0)
script.update(.033)
assert(driver.gamePause and report.result=='进行中')
game.isLive=true
car.timestamp=car.timestamp+16
local startTime=driver.time
script.update(90)
assert(report.result=='进行中' and not driver.gamePause,table.concat(logs,' '):sub(-300))
assert(math.abs(driver.time-startTime-.016)<.00001 and not report.gapThis)
pause()
game.isPaused,game.isLive=false,true
car.timestamp=car.timestamp+320
script.update(.32)
assert(report.gapThis and ctrl==oldInput and report.n==8)
pause()
interact('manual')
game.isPaused,game.isLive=false,true
script.update(.02)
assert(last.state=='中断' and closed==oldClosed+1 and last.serial==serial)
car.isInPit,car.speedKmh,car.speedMs,car.brake,car.gas=true,0,0,0,0
for _,stop in ipairs({'jump','reset','hidden','replay','online','menu'}) do
  again()
  game.isPaused,game.isLive=true,false
  script.update(0)
  if stop=='jump' then onJump()
  elseif stop=='reset' then onSession(0,true)
  elseif stop=='hidden' then script.windowHidden()
  elseif stop=='replay' then game.isReplayActive=true
  elseif stop=='online' then game.isOnlineRace=true
  else game.isPaused,game.isInMainMenu=false,true end
  script.update(.016)
  game.isReplayActive,game.isOnlineRace,game.isInMainMenu=false,false,false
  game.isPaused,game.isLive=false,true
  advance()
  assert(last.state=='中断',stop)
end
print('PASS pause on lap 9, clock reset, genuine gap, pit wait, manual, hidden, car/session reset and eligibility')

-- No new A run and no automatic takeover after interruption. Both user
-- shortcuts must bind to the same last completed seed, even across C/A0.
for _,cfg in ipairs({{'resume_short',{'B1','R'}},{'resume_all',{'B1','B2','C','C30','A0','R'}}}) do
  local serial=last.serial
  interact('tab_benchmark')
  interact(cfg[1])
  assert(last.serial==serial)
  interact('bench_start')
  for j,id in ipairs(cfg[2]) do
    assert(last.serial==serial+j and report.spec.id==id,table.concat(logs,' '):sub(-380))
    if report.spec.paired then assert(report.seed=='23') end
    complete()
    advance()
  end
  assert(report.vsB==0 and report.retention=='达标')
end
print('PASS saved A reused for both 20 and 110 lap follow-ups')

-- Same order as the #14 field run. Existing B1 is stale for this queue.
interact('tab_benchmark')
interact('preset3')
interact('task7')
interact('task2')
local serialBefore=last.serial
game.isWindowForeground=false
interact('bench_start')
assert(last.serial==serialBefore)
game.isWindowForeground=true
interact('bench_start')
assert(report.spec.id=='R' and last.serial==serialBefore+1)
game.isWindowForeground=false
complete(-14538)
assert(report.vsB==nil)
local x0=car.position.x
for _,s in ipairs({{0,.1271,0},{.04,.7346,.002},{.426,.0414,.0084}}) do
  timer=timer+s[1]
  car.speedMs,car.position.x=s[2],x0+s[3]
  script.update(s[1])
end
car.speedMs,car.position.x=.0001,x0+.0126
advance()
assert(last.serial==serialBefore+2 and report.spec.id=='B1' and driver.foreground==false,table.concat(logs,' '):sub(-450))
complete()
advance()
assert(report.vsB==-14538 and last.rows:find('R − B1 前五|-14.538 s',1,true))
assert(restarts==0 and last.state=='完成' and last.serial==serialBefore+2)
print('PASS R then B1 background continuation, pit rebound, fresh comparison and no initial background start')

game.isWindowForeground=true
interact('tab_benchmark')
interact('compare076')
interact()
assert(labels['开始 4 项 · 100 圈'])
interact('shadowEnabled')
interact('bench_start')
game.isWindowForeground=false
for _,id in ipairs({'L','R','O','N'}) do
  assert(report.spec.id==id and not report.shadowEnabled and not report.shadow,id..' '..table.concat(logs,' '):sub(-270))
  if report.spec.recall then assert(report.seed=='23') end
  complete((id=='N' or id=='R') and -300 or 0)
  if id=='R' then assert(report.vsLoad==-300) end
  if id=='N' then assert(report.coldLast==-300 and report.coldFirst==-300) end
  advance()
end
assert(last.state=='完成')
game.isWindowForeground=true
interact('tab_benchmark')
interact('shadowEnabled')
interact('cold076')
interact('bench_start')
assert(report.spec.id=='O' and report.shadow and report.shadowEnabled)
complete()
advance()
assert(report.spec.id=='N' and report.shadow and report.shadow.all.n==0)
complete()
advance()
print('PASS integrated L R O N, 100 attempts in background, observer toggle and independent 80-attempt queue')

-- Field #19. CSP hides the app on the same frame as Esc. Keep the
-- in-flight O report, its learned state and the subsequent N task.
interact('tab_benchmark')
interact('cold076')
interact('bench_start')
assert(report.spec.id=='O' and report.shadow)
local serialO,driverO,ctrlO,closedO,shadowO=last.serial,driver,ctrl,closed,report.shadow
report.dash.model.n=2656
for j=1,21 do B.lap(report,j,130000-j*100,true,false,report.dash.model,true) end
driver.pit,driver.dirty,driver.attempts=nil,false,21
car.isInPit,car.lapCount,car.timestamp=false,44,5564881.48
driver.lap,driver.brake,driver.gas=44,0,.68657
ctrl.brake,ctrl.gas,ctrl.steer=0,.68657,.01809
car.speedKmh,car.speedMs,car.gear,car.rpm=186.83,186.83/3.6,4,7739
car.splinePosition=.2889401
a=car.splinePosition*math.pi*2
car.position={x=100*math.cos(a),y=0,z=100*math.sin(a)}
car.look={x=-math.sin(a),z=math.cos(a)}
report.lastStamp=car.timestamp
local function retained()
  assert(report.result=='进行中' and report.n==21 and driverO==driver and ctrlO==ctrl
    and last.serial==serialO and closed==closedO and report.shadow==shadowO,table.concat(logs,' '):sub(-300))
end
local opened=false
ac.isWindowOpen=function(id) assert(id=='main') return opened end
game.isPaused,game.isLive=true,false
script.update(0)
game.isWindowForeground=false
script.windowHidden()
script.update(90)
retained()
game.isWindowForeground=true
local t0=driver.time
game.isPaused,game.isLive,opened=false,true,true
car.timestamp=car.timestamp+16
script.update(90)
retained()
assert(not driver.gamePause and not report.gapThis and math.abs(driver.time-t0-.016)<1e-5)
-- Reverse callback order, duplicate hides and a redraw after the first update.
game.isPaused,game.isLive,opened=true,false,false
script.windowHidden()
script.windowHidden()
script.update(0)
retained()
game.isPaused,game.isLive=false,true
script.update(0)
retained()
opened=true
interact()
car.timestamp=car.timestamp+16
script.update(.016)
retained()
assert(not driver.gamePause and not report.gapThis)
-- Alt-Tab before AC sets isPaused, then non-live while minimized.
game.isWindowForeground,opened=false,false
script.windowHidden()
game.isLive=false
t0=driver.time
for j=1,10 do script.update(1) end
retained()
assert(driver.time==t0)
game.isPaused=true
script.update(1)
game.isWindowForeground,game.isPaused=true,false
script.update(.016)
game.isLive,opened,car.physicsAvailable=true,true,false
script.update(.016)
retained()
assert(driver.gamePause and driver.time==t0)
car.physicsAvailable=true
car.timestamp=car.timestamp+16
script.update(3)
retained()
assert(not driver.gamePause and not report.gapThis and math.abs(driver.time-t0-.016)<1e-5)
-- A live background with an open app must continue to drive.
game.isWindowForeground=false
script.windowHidden()
t0=driver.time
car.timestamp=car.timestamp+16
script.update(.016)
retained()
assert(driver.time>t0 and not driver.foreground)
car.isInPit,car.speedMs,car.speedKmh,car.gas,car.brake=true,0,0,0,0
assert(report.dash.model.n>=2656)
complete()
assert(report.valid==40 and report.cleanN==40 and report.laps[21]==127900 and report.laps[22]==110022)
game.isPaused,game.isLive,opened=true,false,false
script.windowHidden()
timer=timer+90
script.update(90)
assert(last.serial==serialO)
game.isPaused,game.isLive,opened=false,true,true
advance()
assert(last.serial==serialO+1 and report.spec.id=='N' and report.n==0,table.concat(logs,' '):sub(-300))
complete()
advance()
assert(last.state=='完成' and restarts==0)
game.isWindowForeground=true
again()
game.isPaused,game.isLive,opened=true,false,false
script.update(0)
script.windowHidden()
game.isPaused,game.isLive=false,true
advance()
assert(last.state=='中断')
-- A manual stop during the focus pause invalidates the resume token.
opened=true
again()
game.isWindowForeground,game.isPaused,game.isLive=false,true,false
script.windowHidden()
script.update(.016)
game.isWindowForeground=true
interact('manual')
local stopped=last.serial
game.isPaused,game.isLive=false,true
advance()
assert(last.state=='中断' and last.serial==stopped)
print('PASS pause plus CSP hide, O 21 retained, redraw, parked continuation to N and actual close')

interact('tab_benchmark')
interact('short077')
interact()
assert(labels['开始 2 项 · 10 圈'])
interact('bench_start')
assert(report.spec.id=='O5' and report.budget==5)
game.isWindowForeground=false
complete()
advance()
assert(report.spec.id=='N5' and report.budget==5)
complete(-200)
advance()
assert(report.coldFirst==-200 and not report.coldLast and not report.reached and last.state=='完成')
print('PASS 5+5 one-click regression, no extrapolated late score')
