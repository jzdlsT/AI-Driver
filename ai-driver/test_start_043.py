"""Pure Lua seed / search / storage checks, no simulator and no input device."""
import os
from pathlib import Path
import re
import unittest

from test_driver import ROOT, execute

ARCHIVE=ROOT.parent/'build/ai/run-20261221-013747/AIDriver.ini'


class StartTest(unittest.TestCase):
    def lua(self,body):
        old=Path.cwd()
        try:
            os.chdir(ROOT)
            execute("""package.path='./AIDriver/?.lua;'..package.path
local P=require('./pace_search')
local M=require('./experience')
assert(loadfile('AIDriver/AIDriver.lua'))
"""+body)
        finally:
            os.chdir(old)

    def test_seed(self):
        self.lua("""
local m=M.new()
assert(P.initial(m,34,1,false)==1)
assert(P.initial(m,34,1,true)==.92 and P.initial(m,34,.86,false)==.92)
assert(P.initial(m,nil,1,false)==.92 and P.initial(m,34,1,nil)==.92)
m.laps={{pace=1.25,temp=34,grip=1,ms=90000}}
assert(P.initial(m,34,1,false)==1)
table.insert(m.laps,{pace=1.31,temp=34,grip=1,ms=88000})
assert(P.initial(m,34,1,false)==1.25)
assert(P.initial(m,22,1,false)==1)
m.laps[2].ms=96000
assert(P.initial(m,34,1,false)==1)
""")

    def test_panel_and_profile_lookup(self):
        self.lua("""
local function noop() end
local game={isOnlineRace=false,carsCount=1,raceSessionType=4,trackLengthM=628.3,isWindowForeground=true,
  isLive=true,roadGrip=1,rainWetness=0,rainIntensity=0,roadTemperature=34}
local car={physicsAvailable=true,gear=1,gas=0,brake=0,wheelsOutside=0,splinePosition=0,
  speedMs=0,speedKmh=0,steer=0,lapCount=0,autoShift=true,autoClutch=true}
car.wheels={[0]={},[1]={},[2]={},[3]={}}
local old={record=''}
local prior=M.new()
local risk={}
for i=1,M.N do risk[i]=0 end
assert(M.learn(prior,risk,1.22,34,1,true,80000))
assert(M.learn(prior,risk,1.28,34,1,true,79000))
old.record=M.encode(prior)
local logs,seen={},{}
local saved={}
ac={getSim=function() return game end,getCar=function() return car end,SessionType={Hotlap=4,Practice=1},
  onRelease=noop,onCarJumped=noop,onSessionStart=noop,log=function(msg) logs[#logs+1]=msg end,
  getCarID=function() return 'abarth500' end,getTrackFullID=function() return 'fixture' end,
  getTyresName=function() return 'M' end,hasTrackSpline=function() return true end,
  trackProgressToWorldCoordinate=function(s) return {x=100*math.cos(s*math.pi*2),z=100*math.sin(s*math.pi*2)} end,
  getTrackAISplineSides=function() return {x=6,y=6} end,overrideCarControls=function() return {} end,
  storage=function(layout,key)
    if layout.mode then layout.mode='training' layout.pilot043='entry' end
    if key:find('^dyn042:') then return old end
    saved[key]=saved[key] or layout
    return saved[key]
  end}
ui={button=function(label) return label:find('Drive') end,availableSpaceX=function() return 300 end,
  checkbox=noop,inputText=function(_,text) return text end,textColored=noop,
  text=function(msg) seen[#seen+1]=msg end,separator=noop,progressBar=noop,textWrapped=noop}
script,rgbm,vec2={},noop,noop
dofile('AIDriver/AIDriver.lua')
script.windowMain()
script.windowMain()
assert(table.concat(logs,' '):find('training seed=1.22000 source=supported',1,true),table.concat(logs,' '))
assert(table.concat(seen,' '):find('学习中',1,true))
assert(old.record==M.encode(prior))
""")

    def test_search_and_storage(self):
        self.lua("""
local s,x=P.new(1.22),1.22
local backoff=false
for i=1,60 do
  local v,action=P.update(s,x,{valid=x<=1.47,ms=100000-25000*(x-1)})
  if action=='backoff' then backoff=true assert(v==s.best and v<x) end
  x=v
end
assert(backoff and s.best>1.4698 and s.best<=1.47 and s.upper>1.47)
local m=M.new()
local risks={}
for i=1,M.N do risks[i]=0 end
assert(not M.learn(m,risks,1.34,34,1,true,86000))
assert(not M.learn(m,risks,math.huge,34,1,true,86000,true))
assert(not M.learn(m,risks,0/0,34,1,true,86000,true))
assert(M.learn(m,risks,1.34,34,1,true,86000,true))
assert(M.learn(m,risks,1.39,34,1,true,85000,true))
local record=M.encode(m)
assert(not M.decode(record))
assert(P.initial(M.decode(record,true),34,1,false)==1.34)
""")

    @unittest.skipUnless(ARCHIVE.exists(),'Local stint evidence unavailable')
    def test_real_profiles(self):
        lines=ARCHIVE.read_text(encoding='utf8',errors='replace').splitlines()
        snapshots=[m[1] for line in lines if (m:=re.fullmatch(r"[0-9]+='(7,[0-9.,]+)'",line)) and
                   (',140024,0.92,' in m[1] or ',138362,0.92,' in m[1])]
        self.assertEqual(len(snapshots),2)
        for record in snapshots:
            self.lua("local m=assert(M.decode('"+record+"'))\n"+"""
local x,reason=P.initial(m,34,1,false)
print('old/new',M.initial(m,34,1),x,reason)
assert(reason=='supported' and x>1.219 and x<1.221)
assert(x<m.laps[#m.laps].pace)
""")


if __name__=='__main__':
    unittest.main()
