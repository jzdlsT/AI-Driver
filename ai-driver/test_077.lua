package.path='./AIDriver/?.lua;'..package.path
local D=require('./residual')
local S=require('./shadow')
local P=require('./practice')
local Q=require('./test_queue')
local m=D.new()
local p={1,2,3,4,2}
local d=D.predict(m,0,p)
assert(d.net==2 and d.linear==2)
assert(not D.learn(m,d,100,3) and m.n==0)
local prior
local before=m.hidden[1][1]
for i=1,300 do
  local t=i*100
  local prev=d
  d=D.predict(m,t,p)
  if i>1 then assert(D.learn(m,prior,t,3)) end
  prior=prev
end
assert(m.n==299 and math.abs(d.net-3)<.1 and math.abs(d.linear-3)<.1)
assert(m.hidden[1][1]~=before and D.predict(D.new(),0,p).net==2)
D.cut(m)
assert(not D.learn(m,d,30200,5) and not m.err)
local s=S.new()
for i=1,12 do S.tick(s,i*100,130,.5,0,.09,3) end
assert(s.all.paired==4 and s.residual.n==4 and s.turn.paired==4)
S.cut(s)
for i=1,8 do S.tick(s,i*100,120,.5,0,.09,3) end
assert(s.residual.n==4)
S.tick(s,900,120,.5,0,.09,3)
assert(s.residual.n==5)
s.residual.hidden[1][1]=0/0
for i=10,25 do S.tick(s,i*100,120,.5,0,0,3) end
assert(s.disabled and s.all.live>s.all.paired)
print('PASS online residuals, delayed supervision, cut, independent reset and fault isolation')

-- Constant-length connected arc. Arrival is faster only after the first
-- action. Reject free speed from outside the test and downstream losses.
local function sequence(fault)
  local m=P.new(550,function() end)
  m.adaptive=true
  local function lap(trial)
    for j=0,7 do
      local entry=trial and (j>0 or fault=='external') and 32 or 30
      local exit=trial and 32 or 30
      if fault=='exit' and j==3 then exit=trial and 27 or 30 end
      local time=trial and .94 or 1
      if fault=='loss' and trial and j>=3 then time=1.12 end
      local gas=trial and not (fault=='neighbour' and j==1) and 6 or 5
      m.rows[j]={n=10,start=j,finish=j+time,vIn=entry,vOut=exit,g=gas,gas=gas,
        b=0,brake=0,steer=.5,need=2}
    end
    P.cross(m,10)
  end
  lap(false)
  for j=0,7 do m.cells[j].used=not (j==0 and fault=='idle') end
  if fault=='missing' then m.cells[0].pending=false end
  lap(true)
  return m
end
local a=sequence()
assert(a.evidence.accepted==6 and a.evidence.linked==5)
for _,why in ipairs({'idle','external','missing','neighbour','exit','loss'}) do
  assert(sequence(why).cells[1].base==1,why)
end
local q=Q.new({9,10,11,12},true,'car','track')
assert(q.shortComparison and q.coldComparison and q.shortComparison~=q.coldComparison)
print('PASS linked gains and six negative controls, independent short/full queues')

local saved=os.preciseClock
local now=0
os.preciseClock=function() now=now+.0015 return now end
s=S.new()
for j=1,9 do S.frame(s,j*100,120,.5,0,.1) end
os.preciseClock=saved
assert(s.timeout and s.failed and s.calls==3)
print('PASS repeated observer timeout drops diagnostics only')
