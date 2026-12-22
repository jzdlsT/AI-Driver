"""Control, cross-circuit transfer, storage and update regressions. Offline only."""
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from package_app import OUT, REL, FILES_040P1, FILES_041 as FILES
from test_driver import ROOT, execute
from update_022 import package_files
from update_041 import update


class DynamicsTest(unittest.TestCase):
    def lua(self, body):
        old=Path.cwd()
        try:
            os.chdir(ROOT)
            execute("package.path='./AIDriver/?.lua;'..package.path\n"+body)
        finally:
            os.chdir(old)

    def test_similar_corner_new_map(self):
        self.lua("""
local T=require('./transfer')
local A=require('./dynamics')
local function route(radius,sign,name)
  local t={p={},n=240,step=1.8,layout=name,vehicle={lateral=6.6},bank={}}
  for i=0,239 do t.p[i]={k=sign/radius,ds=1.8} end
  A.refresh(t)
  return t
end
local x,y,z=route(32,1,'alpha'),route(34,-1,'beta'),route(108,1,'gamma')
local d={t=x,error=.1,lastCross=0,lat=8.1}
local c={out=0,v=16,slip=.8,spin=.03,grip=1,gear=2,rpm=5300,limiter=8000}
local key=x.p[22].shape
assert(key==y.p[125].shape and key~=z.p[22].shape)
for lap=1,5 do
  for i=1,30 do T.observe(d,c,x.p[22],.02) end
  assert(T.merge(x.bank,d.evidence)==1)
  d.evidence=nil
  if lap<3 then assert(T.factor(x.bank,key,7.1)==1) end
end
local archive=T.encode(x.bank)
assert(not archive:find('alpha') and x.bank[key].n==5)
y.bank=T.decode(archive)
z.bank=T.decode(archive)
assert(A.refresh(y)>0 and y.p[125].learned>1 and y.p[125].learned<=1.06)
assert(A.refresh(z)==0 and z.p[22].learned==1)
local function action(t)
  t.policy='entry'
  local a={t=t,lat=8.1,gas=0,brake=0,thrust=6.5,stopping=10.6,slip=.8,error=0,pace=.92}
  A.step(a,c,.02,125,0)
  return a.reserve
end
local learned=action(y)
y.bank={}
A.refresh(y)
assert(learned>action(y))
for _,why in ipairs({'mixed','dirty','finishing'}) do
  d[why]=true
  for i=1,30 do T.observe(d,c,x.p[22],.02) end
  d[why]=false
  assert(d.evidence==nil)
end
assert(next(T.decode('E23,5,999,0;C1231,12,.,0;'))==nil)
local k=T.key('gt','M',false,true,3,3,'entry')
assert(k~=T.key('gt','H',false,true,3,3,'entry'))
assert(k~=T.key('gt','M',true,true,3,3,'entry'))
assert(k~=T.key('gt','M',false,true,4,3,'entry'))
assert(k~=T.key('gt','M',false,true,3,3,'rollout'))
assert(k~=T.key('other','M',false,true,3,3,'entry'))
""")

    def test_coast_and_warm_start(self):
        self.lua("""
local T=require('./transfer')
local A=require('./dynamics')
local c={gear=3,v=31,limiter=8000,rpm=4900,slip=.1,out=0,spin=0,grip=1,actualGas=0,actualBrake=0}
local d={error=0,t={bank={}},brake=0,gas=0,lastCross=10,lat=0}
local prior=A.engine(c)
for lap=1,5 do
  for i=1,25 do
    T.observe(d,c,{slope=0},.02)
    c.v=c.v-.02*(.18+.00038*c.v^2+.72)
  end
  assert(T.merge(d.t.bank,d.evidence)==1)
  d.evidence,d.coasting=nil,nil
end
assert(T.engine(d.t.bank,c,prior)>prior)
c.disconnected=true
assert(A.engine(c)==0 and T.engine(d.t.bank,c,0)==0)
c.disconnected,c.gear=false,0
assert(A.engine(c)==0)
local m={laps={{ms=150076,temp=31,grip=1,pace=.955},{ms=147317,temp=32,grip=1,pace=.99}}}
assert(A.warm(m,32,1,.92)==.955 and A.warm(m,32,.94,.92)==.92)
assert(A.warm(m,12,1,.92)==.92 and not m.ref)
""")

    def test_not_following_old_curve(self):
        self.lua("""
local D=require('./driver')
for _,policy in ipairs({'entry','rollout'}) do
  local t={p={},n=500,step=1.8,policy=policy,vehicle={lateral=6.6,lock=.4,thrust=6}}
  for i=0,499 do t.p[i]={ds=1.8,x=i*1.8,z=0,k=i==42 and .009 or 0} end
  local c={x=54,z=0,fx=1,fz=0,s=.06,v=40,slip=.1,grip=1,out=0,spin=0,gear=4}
  local d=D.new(t,.92)
  for i=0,499 do t.p[i].v=1 end
  for j=1,50 do D.step(d,c,.02) end
  assert(d.gas==1 and d.brake==0 and d.reserve>0)
  for i=65,120 do t.p[i].k=.034 end
  t.p[0].turn=nil
  require('./dynamics').prepare(t)
  for j=1,25 do D.step(d,c,.02) end
  assert(d.gas==0 and d.brake>.45 and d.reserve<0)
end
""")

    @unittest.skipUnless((OUT/'AIDriver-0.4.1.zip').is_file(),'Needs local release archive')
    @patch('update_030.psutil.process_iter',return_value=[])
    def test_roundtrip(self,unused):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            (root/'acs.exe').touch()
            folder=root/REL
            folder.mkdir(parents=True)
            old=package_files('0.4.0-p1',FILES_040P1)
            for name,data in old.items():
                (folder/name).write_bytes(data)
            def verify(expected):
                self.assertEqual({f.name:f.read_bytes() for f in folder.iterdir()},expected)
            update(root,True)
            verify(old)
            update(root)
            verify(package_files('0.4.1',FILES))
            update(root,rollback=True)
            verify(old)
