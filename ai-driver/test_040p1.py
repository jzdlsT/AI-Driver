"""Regression cases based on the Dec 20 Zandvoort session. No game writes."""
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from package_app import OUT, REL, FILES_040, FILES_040P1 as FILES
from test_driver import ROOT, execute
from update_022 import package_files
from update_040p1 import update
from audit_040 import audit


class PatchTest(unittest.TestCase):
    def test_rollback_on_grass(self):
        self.lua("""
local D=require('driver')
local track=D.build(240*math.pi,function(s)
  return 120*math.cos(2*math.pi*s),120*math.sin(2*math.pi*s),6,6,0
end)
-- Reconstruct a signed speed alternating around -0.8 m/s. The old controller
-- toggled Stop for first at every crossing despite first being engaged.
local origin=track.p[0].x
local c={x=origin+29.67,y=0,z=0,v=.8,s=0,gear=1,fx=0,fz=1,out=4,slip=.2,spin=0,grip=.80}
local d=D.new(track,.92)
for i=1,3300 do
  c.forward=i%2==0 and -.83 or -.77
  c.v=math.abs(c.forward)
  c.x=origin+29.67-i*.0068
  if i>3140 then c.out=0 end
  D.step(d,c,.01)
  assert(d.mode=='Rejoin' and not d.rescue and d.gearRequest==0)
end
assert(d.gas>0 and d.brake==0 and d.hillLaunch)
c.x,c.out,c.forward,c.v=origin+.5,0,2,2
for i=1,65 do D.step(d,c,.01) end
assert(not d.recovery and not d.rescue and d.dirty)
local stopped=D.new(track,.92)
c.x,c.out,c.forward,c.v=origin+29.67,4,-.8,.8
c.clearance=function() return 0,.5,0,0,0 end
for i=1,100 do D.step(stopped,c,.02) end
assert(stopped.gas==0 and stopped.brake>0)
""")

    def test_refused_shift_recovers(self):
        self.lua("""
local G=require('gearbox')
for _,hz in ipairs({30,60,144,469,600}) do
  local d={}
  local c={v=27.8,gear=1,count=6,rpm=7400,limiter=7500,gas=1,brake=0,spin=.02}
  local attempts=0
  for i=1,hz*8 do
    local dir=G.step(d,c,1/hz)
    if dir~=0 then
      attempts=attempts+1
      assert(dir==1)
      if attempts==4 then
        assert(d.shift.direct and d.shift.target==2)
        c.gear,c.rpm=2,5500
      end
    end
  end
  assert(attempts==4 and d.missed==0 and d.shiftFault and not d.shiftAbort)
end
""")

    def test_logger_survives_repeated_handover(self):
        self.lua("""
local O=require('./observer')
local rows,ends=0,0
ac={log=function(s)
  if s:match('^AD40|ROW|') then rows=rows+1 end
  if s:match('^AD40|END|') then ends=ends+1 end
end}
local car={wheels={[0]={},{},{},{}},wheelsOutside=0,splinePosition=.05,speedMs=2}
local d={throttleOverride=0,brakeOverride=0}
local t={carID='fixture',layout='ks_zandvoort',vehicle={drive='RWD'}}
local o=O.new(t,'M')
for i=1,4690 do
  car.timestamp=i*1000/469
  O.sample(o,d,car,{}, {},1/469)
end
assert(rows>190 and rows<=224)
O.close(o,'manual')
car.splinePosition=.84
d.recovery=true
for _=1,2 do
  local a=O.new(t,'M')
  for i=1,5000 do car.timestamp=car.timestamp+50 O.sample(a,d,car,{}, {},.05) end
  O.close(a,'manual')
end
assert(rows==8500 and ends==3)
""")

    def lua(self,body):
        old=Path.cwd()
        try:
            os.chdir(ROOT)
            execute("package.path='./AIDriver/?.lua;'..package.path\n"+body)
        finally:
            os.chdir(old)

    @unittest.skipUnless((OUT/'run-20261220-135305/AIDriver.ini').exists(),'Local evidence only')
    def test_real_evidence(self):
        data=audit(OUT/'run-20261220-135305')
        self.assertEqual(data['first_interval_seconds'],[332.15,1230.8])
        self.assertEqual(data['recovery']['recovery=Stop for first'],168)
        self.assertEqual([r['gears'] for r in data['laps'][2:]],[[1]]*4)
        self.assertFalse(data['log'][0]['integrity'])

    @unittest.skipUnless((OUT/'AIDriver-0.4.0-p1.zip').is_file(),'Needs pinned archive')
    @patch('update_030.psutil.process_iter',return_value=[])
    def test_patch_and_rollback(self,unused):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            (root/'acs.exe').touch()
            folder=root/REL
            folder.mkdir(parents=True)
            old=package_files('0.4.0',FILES_040)
            for name,data in old.items():
                (folder/name).write_bytes(data)
            def check(expected):
                self.assertEqual({f.name:f.read_bytes() for f in folder.iterdir()},expected)
            update(root,True)
            check(old)
            update(root)
            check(package_files('0.4.0-p1',FILES))
            update(root,rollback=True)
            check(old)
