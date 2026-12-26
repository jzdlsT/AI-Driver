package.path='./AIDriver/?.lua;'..package.path
local G=require('./gearbox')
local function shift()
  local d={t={vehicle={}},steer=0}
  local c={gear=2,rpm=6215,limiter=6500,count=4,gas=1,brake=0,spin=0,v=66/3.6,currentKmh=69}
  assert(G.step(d,c,.01)==1)
  c.gear,c.rpm,c.currentKmh=3,6470,105
  for i=1,32 do assert(G.step(d,c,.01)==0,'false 3->4 at tick '..i) end
  c.rpm=4090
  for i=1,10 do assert(G.step(d,c,.01)==0) end
  c.v,c.rpm=102/3.6,6314
  assert(G.step(d,c,.01)==1,'real fourth gear suppressed')
end
shift()
print('PASS session 18 shift flare')
local L=require('./stint_log')
local db={}
local function storage(layout,k)
  db[k]=db[k] or layout
  return db[k]
end
for run=1,10 do
  local log=L.open(storage,7,'unit')
  for lap=1,250 do
    L.note(log,'CROSS count='..lap..' valid=true ACms=130000 samples=14000')
    for i=1,50 do L.note(log,'RUN t='..i) end
    L.note(log,'score site=up')
  end
  assert(log.db.laps==250 and log.db.events==250)
  assert(log.db.laps1:find('CROSS count=1 ') and log.db.laps16:find('CROSS count=250 '))
  for j=1,160 do
    if j==50 then L.note(log,'shift timeout gear=4') end
    L.sample(log,{time=j*.06,gas=1,brake=0,steer=0},{s=0,v=18,gear=3,rpm=4200},1)
  end
  assert(log.db.clip1:find('Q 2.400') and log.db.clip1:find('Q 6.000'))
  L.flush(log,'parked')
  assert(log.db.last=='parked' and log.id==run)
end
print('PASS 10 activations x 250 lap journal and fault windows')
local D=require('driver')
local ring=D.build(240*math.pi,function(s)
  return 120*math.cos(2*math.pi*s),120*math.sin(2*math.pi*s),5,5,0
end)
ring.policy='self'
ring.vehicle={braking=10,thrust=5,lock=.48,wheelbase=2.5,lateral=6.6}
for _,side in ipairs({1,-1}) do
  for _,v in ipairs({0,26,37}) do
    local d=D.new(ring)
    local h=math.pi/2
    local c={x=120+side*20,z=0,y=0,gear=1,v=v,s=0,slip=0,spin=0,grip=.7}
    local switches,sign,dt=0,0,1/60
    for tick=1,2400 do
      c.out=math.abs(math.sqrt(c.x*c.x+c.z*c.z)-120)>5 and 4 or 0
      c.fx,c.fz=math.cos(h),math.sin(h)
      D.step(d,c,dt)
      if not d.recovery then break end
      if math.abs(d.steer)>.15 then
        if sign*d.steer<0 then switches=switches+1 end
        sign=d.steer>0 and 1 or -1
      end
      assert(d.gas*d.brake==0)
      c.v=math.max(0,c.v+dt*(5*d.gas-9.5*d.brake-.17))
      h=h+c.v*dt*math.tan(.48*d.steer)/2.5
      c.x,c.z=c.x+math.cos(h)*c.v*dt,c.z+math.sin(h)*c.v*dt
    end
    print('rejoin',side,v,d.time,switches,d.error)
    assert(not d.recovery and c.out==0 and switches<5)
  end
end
for _,offset in ipairs({-1,1}) do
  local d=D.new(ring)
  d.finishing,d.gas=true,.9
  local h=math.pi/2
  local c={x=120+offset,z=0,y=0,v=27,s=0,slip=0,spin=0,grip=1,out=0}
  for i=1,800 do
    c.fx,c.fz=math.cos(h),math.sin(h)
    D.step(d,c,.02)
    assert(d.gas==0 and d.brake>0 and d.limit=='finish')
    c.v=math.max(0,c.v-.02*10*d.brake)
    h=h+c.v*.02*math.tan(.48*d.steer)/2.5
    c.x,c.z=c.x+math.cos(h)*c.v*.02,c.z+math.sin(h)*c.v*.02
    assert(math.abs(math.sqrt(c.x*c.x+c.z*c.z)-120)<5)
  end
  assert(c.v==0 and d.steer==0)
end
print('PASS independent controlled finish')
local E=require('./capability')
local R=require('./response')
local Dash=require('./dashboard')
local data={model=R.new(),ffb={cells={}}}
local cold=E.build(data,ring.vehicle,5)
assert(E.reserve(cold,25,0)==.63)
data.model.cells[20004]={w=20,mean=7,m2=0}
assert(E.reserve(E.build(data,ring.vehicle,5),25,0)==.63)
data.model.cells[20004].mean=13
local strong=E.build(data,ring.vehicle,5)
assert(E.reserve(strong,25,0)>.7 and E.reserve(strong,25,0)>E.reserve(strong,75,0))
data.model.cells[20004]=nil
local a=E.get(cold,25)
assert(a<ring.vehicle.lateral*1.17 and cold.supported==0)
for dir=0,1 do
  local i=4*120+dir*20
  data.ffb.cells[i+1]={n=24,x=.055,f=.25,var=.003}
  data.ffb.cells[i+3]={n=24,x=.13,f=.33,var=.003}
end
data.model.n=400
for _,key in ipairs({10204,10206}) do data.model.cells[key]={w=42,mean=3,m2=.1} end
local env=E.build(data,ring.vehicle,5)
local lat,drive=E.get(env,25)
assert(env.supported==1 and lat>E.get(env,10) and drive<4)
db['lab050:old:']={model=R.encode(data.model)}
local new=Dash.open('lab051:old:',storage,1)
assert(new.model.n==400)
new.model.n=404
assert(Dash.save(new) and R.decode(db['lab050:old:'].model).n==400)
assert(Dash.open('lab051:other:',storage,1).model.n==0)
local C=require('./corner_response')
local P=require('./local_policy')
local m=C.new(1000,function() end)
local track={p={},n=8}
for i=0,7 do track.p[i]={x=i,z=0,ds=1,freeLo=-.5,freeHi=.5} end
local d={corner=m,t=track,error=0,steer=.12,brake=.5,gas=0,time=0,lap=1}
local c={s=.1,v=20,out=0,gear=3,rpm=6000,limiter=8000,brake=.5,gas=0,spin=0,lowerKmh=145}
d.probe={kind='line',at=104,step=.8,speed=20}
local x,z=P.aim(d,c,0,4,4,4,0)
assert(x==4 and z==.5 and d.probe.used)
track.p[2].freeHi=.03
x,z=P.aim(d,c,0,4,4,4,0)
assert(z==.03)
c.out=2
x,z=P.aim(d,c,0,4,4,4,0)
assert(z==0)
c.out=0
d.t.vehicle={}
d.probe=nil
assert(G.step(d,c,.01)==0)
d.probe={kind='rotate',step=.04,gear=3}
c.rearLock=.2
assert(G.step(d,c,.01)==0 and not d.probe.used)
c.rearLock=0
assert(G.step(d,c,.01)==-1 and d.probe.used)
P.accept(m,{kind='up',key='up-3-2',threshold=.91,speed=20,at=100,gear=3})
assert(P.gear(d,c).threshold==.91)
d.error,d.slip,d.beta=2,1.28,.09
for i=1,10 do d.time=i*.02 C.observe(m,d,c,.02) end
assert(not P.gear(d,c) and C.factor(m,100,20)<1)
assert(C.factor(m,400,20)==1)
print('PASS envelope, prior isolation, corridor and rotation guards')
