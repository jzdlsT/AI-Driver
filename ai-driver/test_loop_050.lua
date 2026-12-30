-- Self-contained, no game files or stored telemetry. Run from ai-driver.
local pi=math.pi
local suite=arg and arg[1]=='compare'
local tight=suite and arg[2]=='tight'
local r,straight=tight and 38 or 63,tight and 210 or 380
if suite and arg[2]=='holdout' then r,straight=51,305 end
if suite and arg[2]=='blind' then r,straight=46,433 end
if suite then
  if arg[3]=='low' then plant050={drive=.68,brake=9,grip=.83,aero=0,fade=.26}
  elseif arg[3]=='blind' then plant050={drive=1.15,brake=11,grip=.91,aero=.001,fade=.19}
  elseif arg[3]=='mid' then plant050={drive=.91,brake=12,grip=.95,aero=.0007,fade=.15}
  else plant050={drive=1.28,brake=15,grip=1.06,aero=.0016,fade=.08} end
end
length=2*(straight+pi*r)
points={}
slug='synthetic-stadium'
local n=math.floor(length/1.8+.5)
for i=0,n-1 do
  local s=(length*i/n+straight*.4)%length
  local x,z
  if s<straight then x,z=s,0
  elseif s<straight+pi*r then
    local a=(s-straight)/r
    x,z=straight+r*math.sin(a),r*(1-math.cos(a))
  elseif s<2*straight+pi*r then x,z=2*straight+pi*r-s,2*r
  else
    local a=(s-2*straight-pi*r)/r
    x,z=-r*math.sin(a),r*(1+math.cos(a))
  end
  points[i+1]={x,z,7,7}
end
gt,manual,trainingHz,trainingSteer=true,true,30,.483
trainingVariant='wide-lock'
if learningFixture then
  if learningFixture.circuit then learningFixture.circuit() end
  trainingHz=learningFixture.hz or trainingHz
  trainingMu=learningFixture.mu or trainingMu
end
local function test(freeze)
  local first,saved,frames,scores,faults=true,{},0,0,0
  runs=suite and (tonumber(arg[6]) or 11) or freeze and 3 or 15
  local timed,guards,failures,rescues={},0,0,0
  local attempted,observed=0,0
  function trainingTest(ac,ui,car,sim)
    -- Production CSP supplies a camera enum. Missing enum is a separate test.
    ac.CameraMode={Cockpit=1}
    sim.cameraMode=ac.CameraMode.Cockpit
    sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
    car.tractionControlMode,car.absMode,car.ffbMultiplier=3,3,1
    ac.getTyresName=function() return 'M' end
    ac.storage=function(layout,k)
      if layout.mode then layout.mode='training' layout.goal=runs-1 layout.pilot043='self' end
      saved[k]=saved[k] or layout
      return saved[k]
    end
    ui.button=function(label)
      if first and label:find('Drive') then first=false return true end
    end
    ui.checkbox=function(label) return first and freeze and label:find('固定对照')~=nil end
    ui.inputText=function(_,s) return s end
    if learningFixture then learningFixture.setup(ac,sim) end
    local sink=ac.log
    ac.log=function(msg)
      local ms=msg:match('CROSS count=%d+ valid=true ACms=(%d+)')
      if ms then timed[#timed+1]=tonumber(ms) end
      if arg and arg[5]=='audit' and (msg:find('^AD50 explore ') or msg:find('^AD50 effect ') or msg:find('^AD50 score ')) then print(msg) end
      if arg and arg[5]=='trace' and (msg:find('^AD50 guard ') or msg:find('^AIDriver | RUN') or msg:find('brake start')) then print(msg) end
      if msg:find('^AD50 guard ') then guards=guards+1 end
      if msg:find('shift timeout') or msg:find('journal unavailable') then failures=failures+1 end
      local asked,acted=msg:match('^AD50 practice asked=(%d+) observed=(%d+)')
      if asked then
        attempted=attempted+tonumber(asked)
        observed=observed+tonumber(acted)
      end
      if msg:find('^AD50 F ') then frames=frames+1 end
      if msg:find('^AD50 score ') then scores=scores+1 if not suite or arg[5]=='scores' then print(msg) end end
      if msg:find('^AD50 disabled') or msg:find('^AIDriver error') then
        faults=faults+1 print(msg)
      end
      if msg:find('AIDriver recovery=Rejoin',1,true) then rescues=rescues+1 end
      sink(msg)
    end
  end
  function dashboardTest(ui,car,sim,t)
    car.timestamp=t*1000
    if learningFixture then learningFixture.tick(car,sim,t) end
    sim.isWindowForeground=math.floor(t/17)%2==0
  end
  dofile('benchmark.lua')
  print('stadium',freeze and 'fixed' or 'self',trainingResult,frames,scores,faults)
  if suite then
    local sum=0
    for _,ms in ipairs(timed) do sum=sum+ms end
    print('RESULT',arg[2],arg[3],arg[4],#timed,sum/math.max(1,#timed),guards,failures,scores,faults)
    print('REJOINS',rescues)
    print('BUDGET',table.concat(timed,','),guards,failures,faults)
    local rejected=learningFixture and learningFixture.rejected or 0
    assert(#timed==runs-1-rejected and failures==0 and faults==0)
    assert(trainingResult==(rejected==0))
    if freeze then assert(frames==0 and scores==0) end
    return
  end
  assert(faults==0 and trainingResult)
  if freeze then assert(frames==0 and scores==0 and attempted==0)
  elseif legacySchedule then assert(frames>0 and scores>0)
  else assert(attempted>0 and observed>0) end
end
if suite then test(arg[4]=='fixed') else
  test(false)
  test(true)
  legacySchedule=true
  require('./trials').enablePractice=function() end
  test(false)
end
