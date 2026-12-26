"""Offline regression for the 0.4.5 instrument stream and diagnostics."""
import unittest
import test_041
from test_driver import load_track, AC


class Calibration(unittest.TestCase):
    lua=test_041.DynamicsTest.lua

    def test_foreground_background_and_no_draw(self):
        self._stint(False)

    def test_zandvoort_50_laps(self):
        self._stint(True)

    def _stint(self,long):
        layout='ks_zandvoort' if long else 'ks_vallelunga/club_circuit'
        self.lua(load_track(AC/'content/tracks'/layout)+f"slug='{layout}'\n"+"""
local endurance=slug=='ks_zandvoort'
gt,manual,runs,trainingHz=true,true,endurance and 51 or 3,30
if endurance then trainingSteer=.279 trainingVariant='narrow-lock' trainingSeconds=8500 end
local function trial(mode)
  local saved,first,prior,key,fg,bg,wheel,lifts,shifts={},true,0,nil,0,0,0,0,0
  function trainingTest(ac,ui,car,sim)
    sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
    car.tractionControlMode,car.absMode,car.ffbMultiplier=3,3,1
    ac.getTyresName=function() return 'M' end
    ac.storage=function(layout,k)
      if layout.mode then layout.mode='training' layout.goal=runs-1 end
      if k:find('^lab051:') and not k:find(':wheel:') then key=k end
      saved[k]=saved[k] or layout
      return saved[k]
    end
    ui.button=function(label)
      if first and label:find('Drive') then first=false return true end
    end
    ui.inputText=function(_,s) return s end
    local sink=ac.log
    ac.log=function(msg)
      assert(not msg:find('trace disabled'),msg)
      if msg:find('AD45 lift ') then lifts=lifts+1 end
      if msg:find('AD45 gear ') then shifts=shifts+1 end
      if msg:find('CROSS count=') then
        fg=tonumber(msg:match('fgFit=(%d+)'))
        bg=tonumber(msg:match('bgFit=(%d+)'))
        wheel=tonumber(msg:match('wheel=(%d+)'))
        local total=tonumber(msg:match('samples=(%d+)'))
        assert(fg+bg==total and total>prior)
        if endurance then print('STINT',msg) end
        prior=total
      end
      sink(msg)
    end
  end
  function dashboardTest(ui,car,sim,t)
    car.timestamp=t*1000
    -- Synthetic wheel output, not a force label from the simulator.
    if not endurance then car.ffbFinal=math.sin(t)*.55 end
    sim.isWindowForeground=mode=='fg' or mode=='nodraw' or mode=='switch' and math.floor(t)%2==0
    if mode=='fg' then script.windowMain() script.windowMain() end
  end
  dofile('benchmark.lua')
  assert(trainingResult and key and prior>0 and (endurance and wheel==0 or not endurance and wheel>0))
  assert(lifts>0 and shifts>0 and saved['driver045:trace:'].clip1:find('lift session=',1,true))
  if mode=='bg' then assert(fg==0 and bg>0)
  elseif mode=='switch' then assert(fg>0 and bg>0)
  else assert(bg==0 and fg>0) end
  print('045',slug,'mode fgFit bgFit wheel lifts shifts',mode,fg,bg,wheel,lifts,shifts)
  local model=saved[key].model
  if endurance then assert(model~='') return model end
  assert(model~='' and saved[key..'wheel:1.00000:'].model~='')
  return model..saved[key..'wheel:1.00000:'].model
end
if endurance then trial('bg') return end
local baseline=trial('fg')
for _,mode in ipairs({'bg','nodraw','switch'}) do assert(baseline==trial(mode),mode) end
""")

    def test_stale_clock_freeze_shift_and_profile(self):
        self.lua("""
local B=require('./dashboard')
local R=require('./response')
local data={}
local function store(layout,key)
  data[key]=data[key] or layout
  return data[key]
end
local old=B.open('lab043:unit:',store)
for j=1,100 do
  B.step(old,j/10,60+j,2,1,0,.16,nil,5,10,false,.45,1)
end
assert(old.model.n>0 and B.save(old))
local raw=old.store.model
local b=B.open('lab045:unit:',store,1)
assert(b.model.n==old.model.n and b.store.model=='')
local function step(t,why,g)
  B.step(b,t,60+t*10,g or 2,1,0,.16,why,5,10,true,.45,1)
end
for i=1,40 do step(1) end
assert(b.bg==0 and b.ffb.n==0)
for i=1,12 do step(1+i*.3) end
assert(b.bg==0 and b.ffb.n==0)
for i=1,14 do step(i*.1,i%2==1 and 'shift' or nil) end
assert(b.bg==0 and b.ffb.n==0)
for i=1,40 do step(i*.1,'frozen') end
assert(b.bg==0 and b.ffb.n==0 and not B.save(b))
for i=1,40 do step(i*.1) end
assert(b.bg>0 and b.fg==0 and b.ffb.n>0 and B.save(b))
local next=B.open('lab045:unit:',store,1)
assert(R.encode(next.model)==b.store.model and next.ffb.n==b.ffb.n)
assert(B.open('lab045:unit:',store,2).ffb.n==0)
assert(old.store.model==raw)
assert(B.open('lab045:other:',store,1).model.n==0)
assert(not B.open('lab045:unit:',function() return {model='corrupt'} end,1).store)
""")

    def test_steering_force_evidence(self):
        self.lua("""
local F=require('./steering_response')
local m=F.new()
local t=0
local function sample(s,y,speed)
  for i=1,20 do
    t=t+.1
    F.push(m,t,speed or 125,s,.75,0,y)
  end
  return m.status
end
assert(sample(.06,.20)=='pending')
assert(sample(.14,.46)=='supported')
assert(sample(.22,.37)=='soft')
assert(m.estimate.ratio<.6)
assert(sample(-.22,-.37)=='pending')
assert(sample(.22,.37,95)=='pending')
local n=m.n
assert(sample(.22,1)=='clip' and m.n==n)
assert(sample(.22,nil)=='idle' and m.n==n)
assert(sample(.22,0)=='pending' and m.n==n)
local raw=F.encode(m)
assert(F.decode(raw).n==n and not F.decode(raw..'|'))
assert(not F.decode('wheel1|3|501,3,0.12,nan,0'))
""")

    def test_gear_response_and_unsupported_comparison(self):
        self.lua("""
local R=require('./response')
local m=R.new()
local function train(gear,gas,brake,net,steer)
  for r=1,75 do
    R.cut(m)
    for i=0,6 do
      local v=24+net*(i*.1-.25)+r*.015
      R.push(m,i*.1,math.floor(v*3.6+.5),gear,gas,brake,steer or 0,5,10)
    end
  end
end
train(1,1,0,7)
assert(R.contrast(m,87,1,2,0,5)==nil)
train(2,1,0,4)
train(1,1,0,3,.2)
local delta,sd,bend,noise=R.contrast(m,87,1,2,0,5)
assert(delta< -2 and bend< -3 and sd>=0 and noise>=0)
train(1,0,0,-2)
train(2,0,0,-1)
train(1,0,.8,-11.6)
train(2,0,.8,-7.4)
local _,b1,c1=R.predict(m,87,1,0,5,10)
local _,b2,c2=R.predict(m,87,2,0,5,10)
print('045 synthetic gear brakes and coast',b1,b2,c1,c2)
assert(b1>b2+2 and c1>c2+.6)
assert(math.abs(b1-12)<1 and math.abs(b2-8)<1)
""")

    def test_lift_ring_and_shift_diagnostics(self):
        self.lua("""
local T=require('./action_trace')
local R=require('./response')
local store,events
local function storage(layout)
  store=store or layout
  return store
end
local t=T.new(storage,2)
local d={t={dash={model=R.new()},vehicle={thrust=6}},time=0,lap=2,limit='power',
  error=0,slip=.12,lat=4,preview=128,reserve=1.4,horizonTurn=.003,utilization=.45,rawGas=1,rawBrake=0}
local c={s=.25,v=34,gear=2,rpm=6900,actualGas=1,actualBrake=0}
local input={gas=1,brake=0,steer=.05}
local shifts,lifts=0,0
local function sink(s)
  if s:find('^gear ') then
    assert(s:find('nextDriveDelta=NA'))
    shifts=shifts+1
  elseif s:find('^lift ') then lifts=lifts+1 end
end
for i=1,100 do
  d.time=i*.01
  d.filter=i==31 and 'weak' or 'none'
  if i==33 then d.shift={target=3} end
  if i==42 then d.shift=nil end
  T.step(t,d,c,input,sink)
end
assert(lifts==1 and shifts==1)
assert(store.serial==1 and store.clip1:find('filter=weak'))
assert(store.clip1:find('F 0.010') and store.clip1:find('F 0.310') and store.clip1:find('F 0.960'))
assert(T.new(storage,3).serial==1)
local before=store.clip1
for i=1,32 do
  d.time=d.time+.1 input.gas=1
  T.step(t,d,c,input,sink)
  d.time=d.time+.1 input.gas=.91
  T.step(t,d,c,input,sink)
  T.flush(t,sink)
end
assert(store.serial==33 and store.clip1~=before and store.clip1:find('clip=33 '))
assert(not store.clip33)
print('045 event capture',lifts,shifts)
""")

    def test_frozen_render_and_invalid_channels(self):
        self.lua("""
local B=require('./dashboard')
local R=require('./response')
local F=require('./steering_response')
local b=B.open()
local function step(i,reason)
  B.step(b,i*.1,90+i,2,1,0,.1,reason,5,10,true,.3)
end
for i=1,30 do step(i) end
local a,f=R.encode(b.model),F.encode(b.ffb)
assert(b.bg>0 and b.ffb.n>0)
for i=31,60 do
  B.draw(function() end,100,2)
  step(i,'frozen')
end
assert(not b.last and R.encode(b.model)==a and F.encode(b.ffb)==f)
for _,reason in ipairs({'reset','recovery','pit','shift','camera','clutch','manual','handover'}) do
  step(1) step(2,reason) step(3)
  assert(not b.model.window and b.ffb.last)
  B.interrupt(b,reason)
end
assert(R.encode(b.model)==a and F.encode(b.ffb)==f)
B.step(b,12,145,2,1,1,.1,nil,5,10,true,.4)
assert(not b.last and not b.ffb.last)
""")
