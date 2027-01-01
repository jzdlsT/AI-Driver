package.path='./AIDriver/?.lua;'..package.path
local S=require('./shadow')
local P=require('./practice')
local A=require('./adaptive')
local Protocol=require('./protocol')
local Q=require('./test_queue')
local R=require('./response')
local noop=function() end
for _,hz in ipairs({20,30,60,144}) do
  local s=S.new()
  for i=0,3*hz do
    local t=1000*i/hz
    local d,y=S.tick(s,t,80+t*.01,.6,0,.09)
    if d then
      assert(t>=d.t+200 and t<d.t+200+1000/hz+.001)
      assert(math.abs(y-2/3.6*5)<1e-7)
    end
  end
  assert(s.all.n==23 and s.power.n==23 and s.turn.n==23 and s.brake.n==0)
  S.cut(s)
  for j=1,8 do S.tick(s,100*j,100,0,.5,0) end
  assert(s.all.n==23)
  S.tick(s,1001,98,0,.5,0)
  S.tick(s,0,98,0,.5,0)
  S.tick(s,0,98,0,.5,0)
  assert(s.cuts==3 and s.all.n==23)
end
local s=S.new()
local live=R.new()
local old=R.encode(live)
local count=0
local function saved(p) assert(p:find('AD076')) count=count+1 end
for i=0,49 do S.frame(s,i*100,110,0,.4,0,saved,live,3,5,9) end
assert(not s.failed and s.all.live==42 and count==42 and R.encode(live)==old)
S.frame(s,5000,110,0,.4,0,error)
assert(s.failed)
S.frame(s,5100,110,0,.4,0,saved)
assert(count==42)
print('PASS frozen predictors, timing, cuts, duplicates, read-only comparator and observer isolation')

local function fresh()
  local m=P.new(440,noop)
  m.adaptive=true
  return m
end
local function rows(m,start,change,seconds,entry,exit)
  for j=0,2 do
    m.rows[(start+j)%m.n]={n=10,start=j+1,finish=j+1+(seconds or 1),vIn=entry or 30,vOut=exit or 32,
      g=5+(change or 0),gas=5+(change or 0),b=0,brake=0,steer=.5,need=2,press=0,lifts=0}
  end
end
local function attempt(change,seconds,entry,exit)
  local m=fresh()
  rows(m,1)
  P.cross(m,10,true)
  local c=m.cells[1]
  assert(c.pending)
  c.used=true
  rows(m,1,change,seconds,entry,exit)
  P.cross(m,9,true)
  return m,c
end
for _,width in ipairs({.0104,.0199,.02,.0201}) do
  local m=fresh()
  local c=m.cells[1]
  c.bad=1+width
  rows(m,1)
  P.cross(m,9,true)
  assert(c.pending and c.value>1 and c.value<c.bad)
  assert((m.evidence.fine or 0)==(width<.02 and 1 or 0))
  P.abort(m)
  assert(not c.pending and c.base==1)
end
local m,c=attempt(0,.90)
assert(not c.bad and not c.soft and c.base==1 and m.evidence.notSeen==1)
m,c=attempt(1,1.02)
assert(c.soft and not c.bad and c.base==1 and m.evidence.slower==1)
rows(m,1,0,1,35)
P.cross(m,8,true)
assert(not c.soft and c.pending and m.evidence.reopened==1)
m,c=attempt(1,.95,30,29)
assert(c.soft and c.base==1 and m.evidence.exit==1)
m,c=attempt(1,.95,34)
assert(not c.soft and not c.bad and c.base==1 and m.evidence.entry==1)
m,c=attempt(1,.95)
assert(c.base>1 and c.visits==1)
local base=c.base
P.abort(m) -- incident on the confirmed action, not on a pending probe
P.fail(m,1.5*m.width)
assert(c.bad and c.base<base and c.hold and c.danger)
c.hold=nil
c.value=1+(c.bad-1)*.5
c.pending=true
P.fail(m,1.5*m.width)
assert(c.bad<base and not c.pending and c.value==c.base)
m=fresh()
local i=m.n-1
rows(m,i)
m.rows[0],m.rows[1]=nil,nil
P.cross(m,6)
assert(not m.cells[i].pending)
rows(m,i)
P.cross(m,5)
assert(m.cells[i].pending)
P.abort(m)
assert(not m.cells[i].pending and not m.tail)
local x={base=1,stale=3,noise=.08,slope=.02}
assert(not A.step(m,x,{need=.4},.1) and x.defer and not x.bad)
print('PASS adaptive bracket, no effect, comparable loss, new entry, exit, repeated instability, seam and execution noise')

local function cold(t,id,dt,gap)
  local b={budget=40,samples=100,spec=Protocol.modes[id],coldComparison=t,result='完成',wear={},clean={}}
  for j=1,40 do if j~=gap then b.clean[j]=120000-j*100+dt end end
  Protocol.finish(b)
  return b
end
for _,order in ipairs({{9,10},{10,9}}) do
  local t={}
  cold(t,order[1],order[1]==9 and 0 or -500)
  local b=cold(t,order[2],order[2]==9 and 0 or -500)
  assert(b.coldLast==-500 and b.coldFirst==-500 and b.reached=='38 / 33')
end
local t={}
cold(t,9,0,37)
assert(not cold(t,10,-500).coldLast)
assert(Q.summary({8,7,9,10}).total==100)
print('PASS cold comparisons in both orders, no substitute lap or cross-queue result')
