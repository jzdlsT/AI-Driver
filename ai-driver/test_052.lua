-- No simulator, user data, network or external files.
package.path='./AIDriver/?.lua;'..package.path
local A=require('./approach')
local C=require('./corner_response')
local L=require('./stint_log')
local Local=require('./local_policy')
local Actions=require('./trial_actions')
local Zones=require('./trial_zones')
local M=require('./dynamics')
local function empty() end

local m=C.new(2000,empty)
local d={time=1,lap=1,t={length=2000},gas=0,brake=.4,ax052=7}
local c={s=.92,v=58,gear=4,spin=0,out=0}
C.observe(m,d,c,.01)
d.time,d.recovery,c.s,c.v=4.9,{},.01,36
C.observe(m,d,c,.01)
assert(#m.approaches==1 and C.brakeScale(m,1820)<.9 and C.brakeScale(m,150)==1)
assert(C.blocked(m,{at=1850}) and not C.blocked(m,{at=1300}))
assert(C.blocked(m,{at=1540,start=1500,total=300}))
local function onset(corner)
  local t={policy='self',n=1000,length=2000,step=2,p={},vehicle={lateral=7}}
  for i=0,999 do t.p[i]={turn=i<30 and .025 or 0,ds=2,slope=0} end
  local ctx={corner=corner,t=t,thrust=6,stopping=11,gas=1,brake=0,trustBrake=0,
    brakeSD=0,slip=0,error=0,overrun=1,lap=2}
  for i=760,995 do
    local car={v=55,grip=1,gear=4,spin=0,out=0,s=i/1000}
    local _,b=M.step(ctx,car,.033,i,0)
    if b>0 then return i*2 end
  end
  error('no braking before bend')
end
local before,after=onset(nil),onset(m)
assert(after<before)
print('Braking station, normal / after failed entry',before,after)
C.cross(m,true) C.cross(m,true)
assert(not C.blocked(m,{at=1850}) and C.brakeScale(m,1820)>.8)
local new=C.new(2000,empty)
C.observe(new,d,c,.01)
assert(#new.approaches==0)
assert(not A.repeatStop(d,c))
d.time,d.lap=61,2
assert(not A.repeatStop(d,c))
d.recovery=nil A.repeatStop(d,c)
d.recovery,c.s={},.99
assert(A.repeatStop(d,c))
d.recovery=nil A.repeatStop(d,c)
d.recovery,c.s={},.5
assert(not A.repeatStop(d,c))
local q={corner=400,at=100}
local b={committed=true,stopping=11}
c.v=45
for j=1,7 do A.feedback(b,c,.05,q,true,7,-4) end
assert(b.urgent and b.measured==0)
assert(A.feedback(b,c,.05,q,true,7,1)>0)
b.utilization=.9
assert(A.feedback(b,c,.05,q,true,7,1)==0)
b.utilization=0
for _,key in ipairs({'locked','mixed','gap','beta'}) do
  b[key]=.2
  assert(A.feedback(b,c,.05,q,true,7,-4)==0 and not b.urgent and b.measured==nil)
  b[key]=nil
end
assert(A.feedback(b,c,.3,q,true,7,-4)==0)
local rows={}
for i=0,499 do
  local lift=i>=60 and i<79
  rows[i+1]={time=i*.05,distance=i*2,speed=40,gear=3,brake=0,gas=lift and .32 or 1,
    steer=lift and .04 or 0,limit=lift and 'balance' or 'power',filter='none'}
end
local z=Zones.pick(rows,1000,1,{})[1]
assert(z and z.kind=='gas')
rows[65].brake=.5
for _,u in ipairs(Zones.pick(rows,1000,1,{})) do assert(u.kind~='gas') end
z.step=.22
local a={corner=C.new(1000,empty),lap=3,time=30,gas=.4,brake=0}
local car={gear=3,v=40,s=.12,spin=0,out=0}
Local.accept(a.corner,z)
local hint=Local.gas(a,car)
assert(hint and not Local.gear(a,car))
assert(Actions.pedals(hint,a,car,.35,0,2,6)>.55)
for _,key in ipairs({'assisted','override','pit','disconnected','out'}) do
  car[key]=1
  assert(Actions.pedals(hint,a,car,.35,0,2,6)==.35)
  car[key]=nil
end
car.out=0
assert(Actions.pedals(hint,a,car,.35,0,-1,6)==.35)
a.recovery={}
C.observe(a.corner,a,car,.01)
a.recovery=nil
assert(not Local.gas(a,car))
local archive=L.open(function(layout) return layout end,1,'unit')
a.steer,a.look,a.filter=0,21,'none'
for i=1,600 do
  a.time=i*.11
  L.sample(archive,a,car,1)
end
L.flush(archive,'stop')
assert(archive.db.blocks==19 and archive.db.control3:match('block=18') and not archive.db.control17)
print('PASS approach, repeat stop, failed-entry preview, gas reuse, guards and ring archive')
