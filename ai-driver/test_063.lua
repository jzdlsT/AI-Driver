-- Offline checks for controller decisions, not targets from a recorded lap.
package.path='./AIDriver/?.lua;'..package.path
local A=require('./approach')
local T=require('./trials')
local P=require('./practice')
local S=require('./pedal_search')
local function log() end
for _,engine in ipairs({0,.55,1.2}) do
  local last=0
  for i=-400,800 do
    local g=A.drive(i*.01,1.1,engine,5,false)
    assert(g>=last and g-last<.003 and g>=0 and g<=1)
    last=g
  end
  assert(A.drive(-3,1.1,engine,5,false)==0)
  assert(A.drive(.6,1.1,engine,5,true)==0)
  assert(A.drive(.6,1.1,engine,5,false)>0)
  assert(A.drive(8,1.1,engine,5,false)==1)
end
local function interrupt()
  local t=T.new(550,'test',log)
  T.enablePractice(t)
  t.ready=true
  local m=t.practice
  local c=m.cells[0]
  c.base,c.value,c.pending,c.probe=1.12,1.25,true,{kind='press'}
  m.tail,m.rows={[1]={}},{[2]={}}
  T.gate(t,'clock-gap',.21,true)
  assert(t.restoreAge==0 and not t.ready and not c.probe and not c.pending and c.value==1.12)
  assert(not m.tail and not next(m.rows))
  T.gate(t,nil,.03,true)
  return t,{error=.1,mixed=true,verifiedClock=true},{out=0,v=30}
end
local t,d,c=interrupt()
for j=1,18 do
  P.restore(t,d,c,.05,.99,.05)
  assert(not t.ready)
  if j==4 then assert(not t.restore) end
  if j==9 then assert(t.restore>0 and t.restore<1) end
end
assert(t.restore==1)
T.cross(t,{},false,4)
assert(not t.restore and not t.restoreAge and t.ready and not next(t.practice.rows))
for _,reason in ipairs({'camera','profile','takeover','finish','gearbox'}) do
  t,d,c=interrupt()
  T.gate(t,reason,.04,true)
  assert(not t.restoreAge)
end
for _,bad in ipairs({'out','dirty','teleport','spin','long','unverified','reverse','pit'}) do
  t,d,c=interrupt()
  if bad=='out' then c.out=2 elseif bad=='dirty' then d.dirty=true
  elseif bad=='teleport' then d.discontinuity=true elseif bad=='spin' then d.recovery={}
  elseif bad=='unverified' then d.verifiedClock=false elseif bad=='reverse' then c.forward=-5
  elseif bad=='pit' then c.pit=true end
  P.restore(t,d,c,.05,.99,bad=='long' and 1 or .05)
  assert(not t.restoreAge and not t.restore,bad)
end
local function record(delta,exit)
  return {vIn=30,vOut=exit or 34,press=0,lifts=6,need=.01,localBrake=0,actualBrake=0,
    localGas=.35+delta,actualGas=.34+delta,seconds=5-delta}
end
local m=P.new(550,log)
local cell=m.cells[0]
d={trials={ready=true},slip=.2,steer=.01,error=0,t={length=550},utilization=.3,
  brake=0,stopping=12}
c={s=.05,gear=3,v=30}
local function try(actual,exit,assist)
  assert(S.offer(cell,record(0),.55))
  c.assisted=assist
  local g,b=S.apply(m,d,c,.35,0,1.5,10)
  assert(b==0 and ((assist and g==.35) or (not assist and g>.35)))
  S.executed(d,actual and g or .35,0)
  S.score(m,cell,record(.12,exit),0)
  assert(not cell.probe)
  cell.rest=nil
end
try(false,35)
try(true,35,true)
try(true,32)
assert(not cell.learned)
try(true,34)
assert(cell.learned.hold>0)
P.fail(m,25)
assert(not cell.learned)
assert(m.cells[1].hold) -- the neighbouring cell was also guarded
cell=m.cells[3]
local r=record(0)
r.press,r.lifts,r.localBrake,r.actualBrake=5,0,.3,.29
assert(S.offer(cell,r,.7))
c.s=.35
d.committed=true
local g,b=S.apply(m,d,c,0,.30,-3,4)
assert(g==0 and b>.3 and b<=4/12)
S.executed(d,g,b)
local better=record(.1)
better.localBrake,better.actualBrake=.33,.32
S.score(m,cell,better,3)
assert(cell.learned.press>0)
d.locked=true
g,b=S.apply(m,d,c,0,.30,-3,4)
assert(g==0 and b==.30)
print('PASS 063 continuous drive, clocks, attribution, exit cost, pressure, lock relief')
