"""0.4.3 development policy: closed-loop checks with no game control."""
import unittest
import test_041
from test_driver import load_track, AC


class Dashboard(unittest.TestCase):
    lua=test_041.DynamicsTest.lua
    def test_bridge(self):
        self.lua("""
local B=require('./dashboard')
local R=require('./response')
local function sample(fraction)
  local b=B.open()
  for i=0,24 do
    local n=75+i
    B.draw(function(label) assert(label:find('^'..n..' km/h')) end,n+fraction,3)
    B.step(b,i*.1,n+fraction,3,1,0,0,nil,5,10)
  end
  local bytes=R.encode(b.model)
  for i=25,50 do
    B.step(b,i*.1,100+i,3,1,0,0,'frozen',5,10)
  end
  assert(b.model.n>0 and not b.last and not b.model.prev and R.encode(b.model)==bytes)
  return bytes
end
assert(sample(.45)==sample(-.45))
local function key(slot,wet)
  return B.profile('car','track','M',wet,false,1,2,slot)
end
assert(key(1,false)~=key(1,true) and key(1,false)~=key(2,false) and not key(1,nil))
local row={model='corrupt'}
local b=B.open('foo',function() return row end)
assert(b.model.n==0 and not B.save(b) and row.model=='corrupt')
""")

    def test_pace_independence(self):
        self.lua("""
local D=require('./driver')
local B=require('./dashboard')
local function run(pace)
  local t={p={},n=500,step=1.8,policy='self',dash=B.open(),
    vehicle={thrust=6,braking=11,lateral=6.6,wheelbase=2.7,lock=.4}}
  for i=0,499 do t.p[i]={ds=1.8,x=i*1.8,z=0,k=i>70 and .018 or 0,freeLo=-8,freeHi=8} end
  local d=D.new(t,pace)
  local c={x=54,z=0,fx=1,fz=0,s=.06,v=39,slip=.1,grip=1,out=0,spin=0,gear=4}
  local a={}
  for i=1,40 do
    D.step(d,c,.02)
    a[i]=table.concat({d.steer,d.gas,d.brake,d.envelope,d.reserve},',')
    c.x=c.x+.78
    c.s=c.x/900
  end
  assert(not d.recovery and not t.pace and d.brake>0)
  return table.concat(a,'|')
end
assert(run(nil)==run(.78) and run(.78)==run(5))
""")

    def scenario(self,layout,laps=3,context=''):
        self.lua(load_track(AC/'content/tracks'/layout)+f"slug='{layout}';runs={laps+1}\n{context}\n"+"""
gt,manual=not lowPower,not lowPower
local saved={}
local function trial(fixed,cold)
  local logs,first,prior,last,activeKey={},true,nil,0,nil
  function trainingTest(ac,ui,car,sim)
    sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
    car.tractionControlMode,car.absMode=3,3
    ac.getTyresName=function() return 'M' end
    ac.storage=function(layout,key)
      if layout.mode then
        layout.mode,layout.goal='training',runs-1
        assert(layout.pilot043=='self')
        return layout
      end
      assert(not key:find('dyn04') and not key:find('teacher') and not key:find('transfer'),key)
      if layout.model and key:find('^lab050:') and not key:find(':wheel:') then activeKey=key end
      saved[key]=saved[key] or layout
      return saved[key]
    end
    ui.button=function(label)
      if first and label:find('Drive') then first=false return true end
    end
    ui.inputText=function(_,x) return x end
    ui.checkbox=function(label) return first and fixed and label:find('冻结') end
    local sink=ac.log
    ac.log=function(msg)
      if msg:find('dashboard prior=') then prior=tonumber(msg:match('prior=(%d+)')) end
      assert(not msg:find('search decision') and not msg:find('memory prior'))
      if msg:find('CROSS count=') then
        last=assert(tonumber(msg:match('samples=(%d+)')))
        assert(not msg:find('pace='))
        if fixed then assert(last==prior and msg:find('memory=skipped')) end
        print(slug,cold and 'cold' or fixed and 'freeze' or 'learn',msg)
      end
      sink(msg)
    end
  end
  function dashboardTest(ui,car,sim,t) script.windowMain() end
  dofile('benchmark.lua')
  assert(trainingResult and activeKey and prior and (cold and last==0 or last>0))
  if fixed then assert(prior==last) else assert(prior==0 and last>prior) end
  return saved[activeKey].model
end
assert(trial(true,true)=='')
local model=trial(false)
assert(model~='' and trial(true)==model)
""")

    def test_club(self):
        self.scenario('ks_vallelunga/club_circuit')

    def test_abarth_lowgrip(self):
        self.scenario('ks_vallelunga/club_circuit',2,'lowPower=true trainingMu=.86 trainingHz=30')

    def test_mclaren_geometry(self):
        self.scenario('ks_zandvoort',2,"trainingSteer=.279 trainingVariant='narrow-lock'")

    def test_zandvoort(self):
        self.scenario('ks_zandvoort')
