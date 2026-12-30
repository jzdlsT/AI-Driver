package.path='./AIDriver/?.lua;'..package.path
local T,W,P=require('./telemetry'),require('./wear_lab'),require('./protocol')
local B=require('./benchmark')
local fs,store,dirs={},{},{}
function fs.dirExists(path) return dirs[path] end
function fs.createDir(path) if dirs[path] then return false end dirs[path]=true return true end
function fs.save(k,raw,atomic)
  assert(atomic and (not store[k] or k:find('/laps.csv',1,true) or k:find('/report.txt',1,true)))
  store[k]=raw
  return true
end
local car={speedKmh=145,gas=.91,lapCount=0,wheels={},damage={[0]=12}}
for i=0,3 do car.wheels[i]={tyreWear=.03,tyreVirtualKM=0,tyrePressure=28+i} end
local sim={isLive=true,isWindowForeground=true,carsCount=1,tyreConsumptionRate=1}
local a=T.open(fs,'drive','same','test',{n=1,p={[0]={x=0,z=0,ds=4}}})
local b=T.open(fs,'drive','same','test')
assert(not a.failed and not b.failed and a.path~=b.path)
T.note(a,'test=1')
for i=1,400 do T.step(a,.025,{limit='=bad,formula'},car,sim,{gas=.97}) end
assert(a.n==200 and a.part==1 and #a.frames==0 and not a.failed)
local first=assert(store[a.path..'/000001.csv'])
local header,row=first:match('^([^\n]+)\n([^\n]+)')
assert(header==T.header)
local function decode(s)
  local v={}
  for k in (s..','):gmatch('([^,]*),') do v[#v+1]=k end
  return v
end
local keys,values=decode(header),decode(row)
local data={}
assert(#keys==#values)
for i,k in ipairs(keys) do data[k]=values[i] end
assert(data.hand=='AI' and data.gas=='0.91' and data.gas_cmd=='0.97' and data.limit=='_bad formula')
assert(data.damage_0=='12' and data.RR_tyrePressure=='31' and data.FL_tyreWear=='0.03' and data.RL_load=='')
assert(store[a.path..'/000001.log']:find('test=1'))
assert(not store[a.path..'/end.txt']) -- simulated interrupted session
T.step(b,.05,nil,car,sim)
car.lapCount=1
T.step(b,.05,nil,car,sim)
T.close(b,'manual')
assert(b.closed and store[b.path..'/000001.csv']:find(',human,') and store[b.path..'/000002.csv'])
assert(store[b.path..'/end.txt']:find('samples=2') and store[a.path..'/000001.csv']==first)
T.lap(a,1,118940,true,true,false,'test')
T.lap(a,2,150000,false,false,true,'test2')
assert(store[a.path..'/laps.csv']:find('1,118940,1,1,0\n2,150000,0,0,1'))
local old=fs.save
fs.save=function() return false end
T.step(a,1,nil,car,sim)
T.close(a,'disk full')
assert(a.failed and not a.closed and not store[a.path..'/end.txt'])
assert(T.open(fs,'drive','same','test').failed and T.open({},nil,'bad','test').failed)
fs.save=old
local api={allowed=function() return true end,setTyresVirtualKM=function(index,i,x)
  assert(index==0) car.wheels[i].tyreVirtualKM=x
end}
assert(not W.begin(sim,car,nil,true))
sim.isOnlineRace=true
assert(not W.begin(sim,car,api,true))
sim.isOnlineRace=false
car.wheels[0].tyreVirtualKM=1
assert(not W.begin(sim,car,api,true))
car.wheels[0].tyreVirtualKM=0
local w=W.begin(sim,car,api,true)
for i=0,3 do car.wheels[i].tyreVirtualKM=.01 end
assert(W.step(w,sim,car,api,.016) and w.count==4 and car.wheels[3].tyreVirtualKM==0)
car.wheels[1].tyreVirtualKM=.06
api.setTyresVirtualKM=function() end
assert(not W.step(w,sim,car,api,.6))
assert(not W.step(w,sim,car,nil,.1))
sim.tyreConsumptionRate=0
local native=W.begin(sim,car,nil,true)
assert(not native.active and W.step(native,sim,car,nil,.1))
assert(not W.step(w,sim,car,api,.01))
local banks={}
local function storage(layout,k) banks[k]=banks[k] or layout return banks[k] end
local function open(i,profile)
  local b=B.new()
  if not P.open(b,P.select(i),storage,profile,'dry',native,1) then return end
  P.load(b,{model=require('./response').new(),ffb=require('./steering_response').new()})
  B.prepare(b,B.open(storage),storage,profile,'dry',false,function() end)
  return b
end
assert(not open(2,'car'))
local function finish(x,ms,bad)
  for i=1,x.budget do
    x.gapThis=bad and i>=bad
    B.lap(x,i,ms,true,false,x.dash.model,true)
  end
  assert(x.n==x.budget and x.valid==x.n and x.result=='完成')
end
local x=open(1,'car')
x.dash.model.n=5
finish(x,121000)
assert(not open(2,'other'))
local y=open(2,'car')
finish(y,122000,9)
assert(y.cleanN==8 and y.gapLaps==2)
local z=open(3,'car')
finish(z,121500)
assert(z.pairsClean==3 and z.pair=='-0.500 s')
local q=open(3,'car')
finish(q,121500,8)
assert(q.pairsClean==2 and q.pair=='可比圈不足')
local u=open(1,'car')
u.dash.model.n=15
finish(u,121000)
local v=open(3,'car')
finish(v,121500)
assert(v.pair=='待另一组')
local changed=open(2,'car')
changed.dash.model.mae=15
finish(changed,121000)
assert(changed.outcome=='模型已变化')
print('PASS 072',#keys,'columns, unique/partial sessions, disk errors, wear guards, matched frozen seeds')
