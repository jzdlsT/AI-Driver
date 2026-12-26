-- Self-contained, no game files or stored telemetry. Run from ai-driver.
local pi=math.pi
local r,straight=63,380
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
local function test(freeze)
  local first,saved,frames,scores,faults=true,{},0,0,0
  runs=freeze and 3 or 15
  function trainingTest(ac,ui,car,sim)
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
    local sink=ac.log
    ac.log=function(msg)
      if msg:find('^AD50 F ') then frames=frames+1 end
      if msg:find('^AD50 score ') then scores=scores+1 print(msg) end
      if msg:find('^AD50 disabled') or msg:find('^AIDriver error') then
        faults=faults+1 print(msg)
      end
      sink(msg)
    end
  end
  function dashboardTest(ui,car,sim,t)
    car.timestamp=t*1000
    sim.isWindowForeground=math.floor(t/17)%2==0
  end
  dofile('benchmark.lua')
  print('stadium',freeze and 'fixed' or 'self',trainingResult,frames,scores,faults)
  assert(faults==0 and trainingResult)
  if freeze then assert(frames==0 and scores==0)
  else assert(frames>0 and scores>0) end
end
test(false)
test(true)
