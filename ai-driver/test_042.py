"""Offline acceptance for pace search, track limits, controls and upgrade."""
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import test_041
from test_driver import AC, load_track
from package_app import FILES_041, FILES_042 as FILES, OUT, REL
from update_022 import package_files
from update_042 import update

STRAIGHT="""
local D=require('./driver')
local function setup(policy)
  local t={p={},n=500,step=1.8,policy=policy,vehicle={lateral=6.6,wheelbase=2.7,lock=.4,thrust=6}}
  for i=0,499 do t.p[i]={ds=1.8,x=i*1.8,z=0,k=0,freeLo=-8,freeHi=8} end
  local c={x=54,z=0,fx=1,fz=0,s=.06,v=40,slip=.1,grip=1,out=0,spin=0,gear=4,clock=0}
  return D.new(t,.92),c
end
"""

class Acceptance(unittest.TestCase):
    lua=test_041.DynamicsTest.lua

    def test_oversized_probe(self):
        self.lua("""
local P=require('./pace_search')
local s,x=P.new(1,.3),1
local failed=false
for i=1,70 do
  if x>1.1 then failed=true end
  x=P.update(s,x,{valid=x<=1.1,ms=100000-20000*(x-1)})
end
print('Bracket 1.1',s.best,s.upper)
assert(failed and s.best<=1.1 and s.best>1.0998 and s.upper>1.1 and x==s.best)
local r=P.new(1.2)
x=1.2
for j=1,12 do x=P.update(r,x,{valid=x<=.85,ms=100000}) end
assert(r.best and r.best<=.85)
""")

    def test_slides_noise_and_failure(self):
        self.lua("""
local P=require('./pace_search')
local s=P.new(1)
P.observe(s,2.4,6,.02)
local x=P.update(s,1,{valid=true,ms=100000})
assert(s.best==1 and x>1 and x<1.06)
assert(P.update(s,x,{valid=true,ms=99000})==x and s.best==1)
assert(P.update(s,x,{valid=true,ms=100100})==1)
local y=P.update(s,1,{valid=true,ms=100000})
assert(y>1 and y<x)
assert(P.update(s,y,{valid=true,ms=98000})==y)
assert(P.update(s,y,{skip=true})==1 and not s.repeatMs)
assert(P.update(s,y,{valid=false})==1 and s.upper==y)
local r=P.new(1)
P.observe(r,2.4,6,.8)
assert(P.update(r,1,{valid=true,ms=100000})<x)
""")

    def test_wide_lines_and_lost_control(self):
        self.lua(STRAIGHT+"""
for _,policy in ipairs({'entry','rollout'}) do
  for _,side in ipairs({-1,1}) do
    for out=0,3 do
      local d,c=setup(policy)
      c.z,c.out=side*6,out
      for j=1,25 do
        D.step(d,c,.02)
        assert(not d.dirty and not d.recovery and d.diverging==0)
        assert(d.aimOffset*side>4 and d.steer*side<0 and d.brake==0)
        c.x,c.s=c.x+.8,c.s+.8/900
      end
      c.out=4
      for j=1,20 do D.step(d,c,.02) end
      assert(d.recovery and d.dirty)
    end
    local d,c=setup(policy)
    c.z,c.fx,c.fz,c.slip=side*3,.995,side*.1,1.8
    for j=1,20 do D.step(d,c,.02) end
    assert(d.diverging>3 and d.brake>0 and not d.recovery)
  end
end
""")

    def test_gap_and_lock(self):
        self.lua(STRAIGHT+"""
local d,c=setup('entry')
D.step(d,c,.02)
c.clock,c.x,c.s=400,70,70/900
D.step(d,c,.02)
assert(d.gap.verified and d.mixed and not d.recovery)
for j=55,150 do d.t.p[j].k=.04 end
require('./dynamics').prepare(d.t)
for j=1,25 do D.step(d,c,.02) end
local b=d.brake
c.lockSlip=.35
for j=1,8 do D.step(d,c,.02) end
assert(b>.4 and d.brake<b and d.gas==0)
""")

    def test_gear_feedback(self):
        self.lua("""
local G=require('./gearbox')
local box={power={},down={}}
local d={t={vehicle={box=box}}}
local c={v=30,rpm=7450,gear=3,limiter=8000,count=6,spin=0,brake=0,gas=1,lat=0}
box.power[315],box.power[415]={n=3,a=2},{n=2,a=3}
assert(G.step(d,c,.02)==0)
box.power[415].n=3
assert(G.step(d,c,.02)==1)
d.shift=nil
c.rpm,c.gear,c.lowerKmh,c.brake,c.gas=4500,4,125,.6,0
c.rearLock=.14
assert(G.step(d,c,.02)==0)
c.rearLock=0
assert(G.step(d,c,.02)==-1)
c.gear,c.rpm,c.rearLock=3,7900,.14
for j=1,12 do G.step(d,c,.02) end
assert(box.down[4].extra>=.135)
c.gear,c.rpm,c.rearLock=4,4500,0
assert(G.step(d,c,.02)==0)
""")

    @unittest.skipUnless((AC/'content/tracks/ks_vallelunga/club_circuit/ai/fast_lane.ai').is_file(),'Needs local track')
    @unittest.skipUnless((OUT/'AIDriver-0.4.2.zip').is_file(),'Needs release archive')
    def test_training(self):
        count=13 if os.getenv("AI_DRIVER_LONG")=="1" else 6
        # This fixture asserts the original .92 start and frozen 0.4.2 results.
        payload=package_files('0.4.2',FILES)
        modules=''.join("package.preload['./"+name[:-4]+"']=function()\n"+data.decode('utf8')+"\nend\n"
                        for name,data in payload.items() if name.endswith('.lua'))
        application="""local original=dofile
function dofile(file)
  if file=='AIDriver/AIDriver.lua' then return package.preload['./AIDriver']() end
  return original(file)
end
"""
        self.lua(modules+application+f"trainingRuns={count}\n"+load_track(AC/'content/tracks/ks_vallelunga/club_circuit')+"dofile('test_training_042.lua')")

    @unittest.skipUnless((OUT/'AIDriver-0.4.2.zip').is_file(),'Needs release archive')
    @patch('update_030.psutil.process_iter',return_value=[])
    def test_release(self, unused):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            (root/'acs.exe').touch()
            dest=root/REL
            dest.mkdir(parents=True)
            old=package_files('0.4.1',FILES_041)
            new=package_files('0.4.2',FILES)
            for name,data in old.items():
                (dest/name).write_bytes(data)
            def verify(expected):
                self.assertEqual({p.name:p.read_bytes() for p in dest.iterdir()},expected)
            update(root,True)
            verify(old)
            (dest/'driver.lua').write_bytes(b'custom')
            with self.assertRaises(RuntimeError):
                update(root)
            verify(dict(old,**{'driver.lua':b'custom'}))
            (dest/'driver.lua').write_bytes(old['driver.lua'])
            update(root)
            verify(new)
            update(root,rollback=True)
            verify(old)
