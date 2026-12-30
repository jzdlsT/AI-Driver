package.path='./AIDriver/?.lua;'..package.path
local B=require('./benchmark')
local data={}
local function store(fields,key)
  data[key]=data[key] or fields
  return data[key]
end
local db=B.open(store)
assert(#B.history(db)==0)
local function attempt(count)
  local b=B.new()
  B.prepare(b,db,store,'lab:vehicle:track','dry',false,function() end)
  assert(b.n==0 and b.valid==0 and b.best==nil and db.series=='' and not b.avg)
  for i=1,count do B.lap(b,i,100000-i,true,false,{n=i,mae=0}) end
  if count<30 then B.close(b,'manual') end
  return B.history(db)
end
local h=attempt(30)
assert(#h==1 and h[1].state=='完成')
local saved=h[1].rows
h=attempt(2)
assert(#h==2 and h[1].state=='中断' and h[2].rows==saved)
h=attempt(0)
assert(#h==2 and h[1].id==3 and h[2].id==1)
for i=1,7 do h=attempt(30) end
assert(#h==7 and h[1].id==10 and h[6].id==5 and h[7].id==3 and #B.history(db)==7)
local nextRun=B.new()
B.prepare(nextRun,db,store,'lab:vehicle:track','dry',false,function() end)
assert(nextRun.previous.best==99970 and not nextRun.best)
local recovered=B.history(db)
assert(recovered[1].state=='未完成' and recovered[2].id==10 and #recovered==7)
print('PASS 073 fresh display, archived reports, interruption and crash recovery')

local A=require('./axle_budget')
local G=require('./gearbox')
local R=require('./response')
local d={steer=.04,thrust=8,stopping=12,brake=.5,gas=0,overrun=1,
  driveSD=.5,brakeSD=.3,trustBrake=.9,trustGas=.9}
local a=A.new()
local cfg={drive='RWD',wheelbase=2.7,thrust=8}
a.ax,a.conf=-4,1
A.preview(a,d,cfg,40,.77,.05)
assert(not a.forecast)
d.steer=.053
A.preview(a,d,cfg,40,.77,.05)
assert(a.forecast and a.nextRear<a.nextFront and a.futureU>.77 and a.predictedSpeed<40)
assert(A.trail(a,8,6,8,.77,12)<8 and A.trail(a,8,6,6.3,.77,12)==8)
assert(A.pickup(a,.55,.35,.77,.05)==.55)
assert(A.pickup(a,.15,.2,.77,.05)==.15)
assert(A.pickup(a,.6,.2,.77,.05)<.6)
assert(A.pickup(a,1,.25,.77,.05)==1)
d.steer=.025
A.preview(a,d,cfg,40,.77,.05)
assert(A.pickup(a,.6,.2,.77,.05)==.6)
d.mixed=true
A.preview(a,d,cfg,40,.77,.05)
assert(not a.forecast)
A.clear(a)
assert(not a.nextRear and not a.recentPeak)
local m=R.new()
local box={t={policy='self',dash={model=m},vehicle=cfg},thrust=4,preview=100,shiftCost=.1,steer=0}
local c={nextKmh=194,gear=3,count=6,gas=1,brake=0,v=36,rpm=7200,limiter=8000,spin=0,autoClutch=true}
assert(not G.advantage(box,c))
local function fill(g,v)
  m.cells[10000+100*g+6]={w=60,mean=v,m2=0}
end
fill(3,4)
assert(not G.advantage(box,c))
fill(4,4.1)
assert(G.advantage(box,c)<0)
fill(4,6)
assert(G.advantage(box,c)>0)
c.nextKmh=300
assert(not G.advantage(box,c))
c.nextKmh=194
box.preview=3
assert(not G.advantage(box,c))
box.preview=100
box.probe={}
assert(not G.advantage(box,c))
box.probe=nil
assert(G.step(box,c,.05)==1 and box.shift.target==4 and box.paidShift)
local b=B.new()
B.response(b,box,.05)
assert(b.earlyN==1)
print('PASS 073 load transfer, rising load, throttle dip, deceleration and gear overlap')

local T=require('./telemetry')
local paths={}
local fs={dirExists=function() return false end,createDir=function() return true end,
  save=function(path,s) paths[path]=s return true end}
local t=T.open(fs,'test','gap','test')
local sim={isLive=true}
local c={lapCount=1,timestamp=4000}
T.step(t,.05,nil,c,sim)
c.timestamp=5689
T.step(t,.05,nil,c,sim)
T.close(t,'test')
assert(not t.failed and paths[t.path..'/000001.log']:find('physics_ms=1689'))
print('PASS 073 timestamp gap even when render interval is short')
