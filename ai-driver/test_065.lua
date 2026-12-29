-- Offline only. These are synthetic controller events, not a track script.
package.path='./AIDriver/?.lua;'..package.path
local Clock=require('./lap_clock')
local P=require('./practice')
local T=require('./trials')
local Lift=require('./lift_test')
local Line=require('./line_search')
local R=require('./response')
local notes={}
local function record(s) notes[#notes+1]=s end

local function beam()
  return {lap=0,progress=812,awaitStart=true,startSpline=.998,mixed=true,verifiedClock=true},
    {s=.001,v=60,forward=60}
end
local d,c=beam()
assert(Clock.start(d,c,0,.016,4000,.203))
d.progress=4808
assert(select(3,Clock.finish(d,1,4000)))
for _,bad in ipairs({'mixed','reverse','jump','teleport','manual','old'}) do
  d,c=beam()
  if bad=='mixed' then d.verifiedClock=nil elseif bad=='reverse' then c.forward=-2
  elseif bad=='jump' then c.s=.045 elseif bad=='teleport' then d.discontinuity=true
  elseif bad=='manual' then c.override=true end
  assert(not Clock.start(d,c,0,.016,4000,bad=='old' and .9 or .203),bad)
end

local function trace(m,gas,dt)
  for i=0,m.n-1 do
    local a={start=2*i,finish=2*i+dt,n=10,steer=.65,need=6,
      vIn=27,vOut=27,g=gas*10,b=.3,gas=gas*10,brake=.3}
    for j=1,10 do Line.sample(a,{offset=0,heading=0,left=-2,right=3}) end
    m.rows[i]=a
  end
end
local function interrupt()
  local t=T.new(1100,'fixture',record)
  T.enablePractice(t)
  t.ready=true
  local m=t.practice
  trace(m,.2,2)
  P.cross(m,16)
  trace(m,.4,1.9)
  for i=0,17 do m.cells[i].used=true end
  m.index=12
  T.gate(t,'clock-gap',.21,true)
  assert(t.closed and not t.ready and not m.cells[1].pending)
  return t,m
end
for _,atBeam in ipairs({true,false}) do
  local t,m=interrupt()
  if not atBeam then T.gate(t,nil,.03,true) end
  T.cross(t,R.new(),false,12,true)
  assert(m.cells[2].base>1 and m.cells[9].base>1)
  for i=10,17 do
    local x=m.cells[i]
    assert(x.base==1 and x.pending and not x.used and math.abs(x.ref.g-.2)<.0001)
  end
  assert(not m.tail and not t.closed and t.ready)
  T.gate(t,nil,.03,true)
  assert(t.ready and not t.paused)
end
for _,why in ipairs({'takeover','profile','camera','invalid-lap','finish'}) do
  local t,m=interrupt()
  T.gate(t,why,.02,true)
  T.cross(t,R.new(),false,12,false)
  assert(not t.closed and m.cells[1].base==1 and not m.cells[1].pending)
end
local t,m=interrupt()
T.gate(t,nil,.03,true)
T.cross(t,R.new(),false,12,false)
assert(not m.cells[2].pending and m.cells[2].base==1)
-- A verified initial beam starts collection even inside a clock pause.
t=T.new(1100,'fixture',record)
T.enablePractice(t)
T.gate(t,'clock-gap',.21,true)
T.cross(t,R.new(),false,15,false,true)
T.gate(t,nil,.03,true)
assert(t.ready)

local function light(m)
  trace(m,.25,2)
  for _,row in pairs(m.rows) do row.steer=.2 end
  local a=m.rows[6]
  a.peak,a.light,a.room=.14,6,1.2
  m.rows[7].power=true
end
m=P.new(1100,record)
m.round=7
light(m)
P.cross(m,5)
assert(m.lift.i==6 and not m.cells[6].pending)
light(m)
P.cross(m,4)
assert(m.lift.ref and m.lift.ref.localBrake>.025)
local function drive()
  return {t={length=1100},trials={ready=true},slip=.25,steer=.05,error=.1,utilization=.42,
    brake=.07,stopping=12,entryDecel=3,coast=2.1,committed=true},
    {s=6.5/20,v=42,gear=4}
end
d,c=drive()
local g,b=Lift.apply(m,d,c,0,.10,-3)
assert(g==0 and b>0 and b<.1)
Lift.executed(d,g,.1)
assert(not m.lift.used)
d.brake,d.committed=0,false
g,b=Lift.apply(m,d,c,0,0,-.8)
assert(b==0 and g>0 and g<.5)
Lift.executed(d,g,b)
assert(m.lift.used)
light(m)
m.rows[6].finish=m.rows[6].finish-.1
m.rows[6].b,m.rows[6].brake=.1,.1
P.cross(m,3)
assert(m.cells[6].relief)
for _,bad in ipairs({'urgent','locked','recovery','stopAfter','gap'}) do
  d,c=drive()
  d[bad]=true
  g,b=Lift.apply(m,d,c,0,.1,-3)
  assert(g==0 and b==.1,bad)
end
d,c=drive()
assert(select(2,Lift.apply(m,d,c,0,.7,-10))==.7)
P.fail(m,6.5*m.width)
assert(not m.cells[6].relief)
m=P.new(1100,record)
m.round=6
trace(m,.4,2)
for _,a in pairs(m.cells) do a.fresh=true end
Line.cross(m,4)
assert(m.route and m.route.phase==1)
local i=m.route.i
Line.cross(m,3)
assert(m.route.phase==2)
m.index=i
local closed=P.prefix(m,false)
P.abort(m)
P.resume(m,closed,2)
assert(m.route and m.route.phase==2)
local Archive=require('./stint_log')
local db={events=0,laps=0}
local archive={id=9,db=db}
for i,b in ipairs({.12,.7,.42,.12,0}) do
  Archive.pressure(archive,{time=i*.1,lap=2,steer=.09},{actualBrake=b,s=.14})
end
Archive.note(archive,'CROSS count=3')
assert(db.events1:find('peak=0.700 rise=0.100 release=0.300 overlap=0.200',1,true))
Archive.pressure(archive,{time=1,lap=3,steer=0},{actualBrake=.9,s=.14})
Archive.pressure(archive,{time=2,lap=3,steer=0},{actualBrake=0,s=.15})
assert(not archive.strongest)
-- Compare only the bins where the action was attempted. Changes in
-- command without an observed difference must never be promoted.
for _,delta in ipairs({0,.05}) do
  m=P.new(1100,record)
  m.round=7
  light(m)
  P.cross(m,5)
  light(m)
  m.rows[6].bins={[1]={cmd=.3,actual=.3,n=3}}
  P.cross(m,4)
  m.lift.used=true
  light(m)
  m.rows[6].bins={[1]={cmd=.45,actual=.3+delta*3,n=3,active=true}}
  m.rows[6].finish=m.rows[6].finish-.15
  P.cross(m,3)
  assert((m.cells[6].relief~=nil)==(delta>0))
end
print('PASS 065 beam, gap evidence, retry isolation, vetoes, light brake, partial gas and line retry')
