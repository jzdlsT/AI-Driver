package.path='./AIDriver/?.lua;'..package.path
local S=require('./sectors')
local C=require('./corridor')
-- AC lists have a zero-based index and report their actual length.
local function list(...)
  local items={...}
  local v={}
  for i,n in ipairs(items) do v[i-1]=n end
  return setmetatable(v,{__len=function() return #items end})
end
local a=S.new()
local car={currentSector=0,bestSplits=list(0,0),currentSplits=list()}
local function sample(pos,t)
  car.splinePosition,car.lapTimeMs=pos,t
  S.update(a,car,false,false,false,true)
end
local function cross(x,y,valid)
  car.currentSector,car.currentSplits=0,list()
  car.lastSplits,car.previousLapTimeMs=list(x,y),x+y
  S.update(a,car,false,true,valid,true)
end
S.update(a,car,true,false,false,true)
for i=1,999 do sample(i/1000,120*i) end
cross(54000,66000,true)
assert(a.best==120000 and a.pb[1]==54000 and not a.last[1].delta)
sample(.25,29940)
assert(math.abs(a.delta+60)<.01)
sample(.45,53120)
car.currentSector,car.currentSplits=1,list(53120)
sample(.451,53230)
assert(a.live[1].shade=='purple' and a.live[1].delta==-880 and a.pb[1]==54000)
car.isLapValid=false
sample(.49,58000)
assert(not a.delta and not a.live[1])
cross(53120,65900,false)
assert(a.best==120000 and a.pb[1]==54000 and not a.last[1])
car.isLapValid=true
cross(53500,67000,true)
assert(a.last[1].shade=='purple' and a.last[2].shade=='yellow')
cross(53900,65800,true)
assert(a.last[1].shade=='green' and a.last[2].shade=='purple' and a.best==119700)
assert(a.lastDelta==-300 and a.pb[1]==53500)
sample(.30,33000)
assert(not a.delta) -- no same-distance sample
car.lastSplits=list(50000,100000)
car.previousLapTimeMs=119000
S.update(a,car,false,true,true,true)
assert(not a.last[1] and a.pb[1]==53500 and not a.ref)
local b=S.new()
S.update(b,{},false,false,false,true)
assert(not S.view(b))
S.update(b,{bestSplits=list(0,0,0),currentSector=1,currentSplits=list(30500)},false,false,false,true)
local view=S.view(b)
assert(#view.rows==3 and view.rows[2].current and view.rows[1].ms==30500)
print('PASS official splits, invalidation, missing data, 2/3 sectors, 60ms delta and colours')

local pt={}
for j=0,49 do pt[j]={x=j*2,z=0,ds=2,freeLo=-4,freeHi=4} end
local d={t={policy='self',p=pt,n=50,length=100,vehicle={lateral=14}},error=2,steer=0}
local c={x=0,z=2,fx=1,fz=0,v=30,s=0,out=0,grip=1,lat=1}
local function run()
  d.merging=true
  local _,z=C.aim(d,c,0,8,16,16,0)
  assert(z==d.aimOffset and math.abs(z)<=4)
  return z
end
run()
assert(not d.replanned)
d.firstLine=0
local initial=run()
assert(d.replanned and initial>0 and initial<2)
c.fz=.035
assert(run()>initial and d.replanned)
c.fz=0
pt[18].freeHi=.45
assert(run()<initial and d.replanned)
pt[3].freeHi=.10
run()
assert(not d.replanned)
pt[18].freeHi,pt[3].freeHi=4,4
for _,key in ipairs({'recovery','finishing','stopAfter','discontinuity','gap'}) do
  d[key]=true
  run()
  assert(not d.replanned)
  d[key]=nil
end
c.out=1
run()
assert(not d.replanned)
print('PASS merge from actual pose, narrowing ahead, infeasible route and exclusions')

local P=require('./practice')
local t={restoreAge=1,restore=1,log=function() end}
local z={error=2.2,pathError=.3,merging=true,replanned=true}
local vehicle={out=0,v=39,forward=39}
P.restore(t,z,vehicle,.03,.99,.03)
assert(t.restore==1 and not t.ready)
z.replanned=nil
P.restore(t,z,vehicle,.03,.99,.03)
assert(t.restoreAge==0 and not t.restore)
z.merging,z.error=nil,.3
for _=1,29 do P.restore(t,z,vehicle,.03,.99,.03) end
assert(t.restore==1 and not t.ready)
vehicle.out=1
P.restore(t,z,vehicle,.03,.99,.03)
assert(not t.restoreAge and not t.restore)
print('PASS read-only experience during feasible merge, hold and recovery')

local Archive=require('./stint_log')
local ar={id=1,db={events=0,laps=0,blocks=0},pre={}}
for i,steer in ipairs({.08,.01,-.07,-.02,.03}) do
  Archive.sample(ar,{time=i*.1,steer=steer,brake=0,gas=1,merging=true,replanned=true,filter='combined'},
    {actualGas=.8,actualBrake=0,s=i*.01,v=30,gear=3})
end
Archive.note(ar,'CROSS count=2')
assert(ar.db.events1:find('reversals=2') and ar.db.events1:find('merge=5 plan=5 limited=5'))
assert(not ar.exit and not ar.worst)
print('PASS per-lap correction diagnostics')
