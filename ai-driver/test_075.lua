package.path='./AIDriver/?.lua;'..package.path
local M=require('./practice_memory')
local P=require('./protocol')
local Practice=require('./practice')
local Search=require('./pedal_search')
local noop=function() end
local course={n=50,length=1200,line={id='r1'},p={},fixedLine=true}
for i=0,49 do course.p[i]={k=0} end
local function fresh() return Practice.new(course.length,noop,course) end
local a=fresh()
local c=a.cells[0]
c.base,c.value,c.visits,c.pending,c.previous=1.2,1.5,3,true,1.1
c.bad,c.relief,c.learned,c.probe=1.6,.25,{hold=.28,press=.1},{step=.4}
a.cells[2].base,a.cells[2].watch=1.3,1
a.cells[6].base=1.33
a.groups={{pedal={i=0,kind='press',old=.04}}}
local raw,n=M.encode(a)
assert(n==2)
local m=fresh()
assert(M.load(m,raw)==2)
assert(m.cells[0].base==1.2 and m.cells[0].value==1.2 and not m.cells[0].pending and not m.cells[0].probe)
assert(m.cells[0].learned.hold==.28 and m.cells[0].learned.press==.04 and m.cells[0].relief==.25)
assert(m.cells[0].bad==1.6 and m.cells[0].visits==3 and m.cells[2].value==1)
assert(Practice.factor(m,m.width*.5)==1.2)
local load=assert(P.recover({spec=P.select(8),accepted=raw},course,noop))
assert(load.practice.cells[0].base==1.2 and not load.practice.cells[0].learned and not load.practice.cells[0].relief)
local frozen={practice=m,ready=true}
local d={recalled=frozen,slip=0,steer=0,error=0,brake=0,utilization=.1,t=course}
local car={s=.5/m.n,v=33,gear=3}
assert(Search.apply(m,d,car,.5,0,1,10)>.5)
car.spin=.2
assert(Search.apply(m,d,car,.5,0,1,10)==.5)
P.retreat(frozen,0)
assert(m.cells[0].value==1.1 and not m.cells[0].learned and not m.cells[0].relief)
assert(m.cells[6].value==1.33 and c.base==1.2)
for _,bad in ipairs({'',raw:sub(1,-3),raw..'1',raw:gsub('1%.2','0.1')..''}) do
  m=fresh()
  assert(not M.load(m,bad) and m.cells[0].base==1)
end
course.p[3].k=.01
assert(not M.load(fresh(),raw))
course.p[3].k=0
course.line.id='r2'
assert(not M.load(fresh(),raw))
course.line.id='r1'
local db={}
local function store(layout,k) db[k]=db[k] or layout return db[k] end
d={trials={ready=true,practice=a},practiceStore=M.open(a,store,'profile-A')}
assert(not M.save(d,false) and d.practiceStore.accepted=='')
d.tyres={mode='low'}
assert(not M.save(d,true))
d.tyres.mode='base'
assert(M.save(d,true)==2)
assert(select(2,M.open(fresh(),store,'profile-B'))==0)
assert(select(2,M.open(fresh(),store,'profile-A'))==2)
print('PASS geometry, profile, inactive proposals, pedal feedback, local fallback and verified reload')
-- The production trial controller closes and disables itself at its budget.
-- A normal final crossing must still be allowed to commit accepted cells.
local T=require('./trials')
local t=T.new(course.length,'test',noop)
T.enablePractice(t,course)
t.ready=true
t.practice.cells[0].base,t.practice.cells[0].value=1.25,1.45
t.practice.cells[0].pending=true
T.cross(t,{},true,0,true)
assert(t.disabled and t.budgetClosed and not t.ready)
local closed={trials=t,practiceStore={accepted=''}}
assert(M.save(closed,true)==1)
local again=fresh()
assert(M.load(again,closed.practiceStore.accepted)==1 and again.cells[0].value==1.25)
local aborted=T.new(course.length,'test',noop)
T.enablePractice(aborted,course)
aborted.ready=true
T.abort(aborted,'takeover')
assert(not M.save({trials=aborted,practiceStore={accepted=''}},true))
print('PASS final budget close saves approved state, takeover cannot commit')
local B=require('./benchmark')
local function begin(index,condition)
  local b=B.new()
  if not P.open(b,P.select(index),store,'EVO',condition or 'dry',{label='off'},1) then return end
  P.load(b,{model=require('./response').new(),ffb=require('./steering_response').new()})
  if b.spec.recall then
    assert(P.recover(b,course,noop))
    b.recallSeconds,b.gainSeconds=100,20
  end
  B.prepare(b,B.open(store),store,'EVO','dry',true,noop)
  return b
end
local function finish(b,ms,gap)
  for j=1,b.budget do
    b.gapThis=j==gap
    B.lap(b,j,ms,true,false,b.dash.model,true)
  end
  return b
end
assert(not begin(7))
local base=begin(1)
base.dash.model.n=10
base.practice=a
finish(base,121000)
assert(base.savedCells==2 and not begin(7,'wet'))
finish(begin(2),134000)
local prior=base.bank.ref
-- Read legacy A and keep ALL of its fields untouched, including B1/B2.
do
  local legacy={seed=base.bank.seed,local075=base.bank.local075,first='old',plan='old',ref='old'}
  local current={seed='',local075='',first='',ref='',plan=''}
  local function separate(_,k)
    if k:match('^exp076:') then return current end
    return legacy
  end
  for _,i in ipairs({8,7,2}) do
    local f=B.new()
    assert(P.open(f,P.select(i),separate,'EVO','dry',{label='off'},1))
    P.load(f,{model=require('./response').new(),ffb=require('./steering_response').new()})
    if i~=2 then assert(P.recover(f,course,noop)) f.recallSeconds,f.gainSeconds=1,1 end
    B.prepare(f,nil,store,'EVO','dry',true,noop)
    finish(f,121000)
  end
  assert(current.ref~='' and current.first~='' and current.seed=='')
  assert(legacy.ref=='old' and legacy.first=='old' and legacy.local075==base.bank.local075)
end
local r=finish(begin(7),123000)
assert(r.vsA==2000 and r.vsB==-11000 and r.retention=='达标' and r.bank.ref==prior)
assert(finish(begin(7),123001).retention=='未达标')
assert(finish(begin(7),121000,2).retention=='可比圈不足')
r=begin(7)
r.gainSeconds=nil
assert(finish(r,121000).retention=='未观察到修正')
r=begin(7)
r.recallSeconds=nil
assert(finish(r,121000).retention=='未启用')
r=begin(7)
r.bank.local075=''
assert(finish(r,121000).outcome=='局部快照已变化')
assert(not begin(7) and begin(2))
print('PASS A B1 R same-seed windows, incomplete laps, stale or unused snapshot and 2s acceptance')

-- Feed the production controller identical positions and speed. This tests
-- feedback and actuator authority, not lap times in a vehicle simulation.
local D=require('./driver')
local Corner=require('./corner_response')
local ring=D.build(240*math.pi,function(s)
  return 120*math.cos(2*math.pi*s),120*math.sin(2*math.pi*s),5,5,0
end)
ring.policy,ring.freeze='self',true
ring.dash={model=require('./response').new()}
ring.vehicle={braking=10,thrust=5,lock=.48,wheelbase=2.5,lateral=6.6}
local source=Practice.new(ring.length,noop,ring)
for _,cell in pairs(source.cells) do
  cell.base,cell.value,cell.visits,cell.pending=1.25,1.55,4,true
end
local record=M.encode(source)
for k=1,20 do
  local other=Practice.new(ring.length,noop,ring)
  assert(M.load(other,record)==source.n and M.encode(other)==record)
end
local function drive(hz,v,mode)
  local d=D.new(ring)
  d.corner=Corner.new(ring.length,noop)
  if mode~='base' then
    d.recalled=P.recover({accepted=record},ring,noop)
    d.recalled.ready=mode~='out'
  end
  for i=1,hz do
    local s=(i-1)/hz*v/ring.length
    local angle=s*2*math.pi
    local car={s=s,x=120*math.cos(angle),z=120*math.sin(angle),y=0,gear=3,v=v,out=0,
      fx=-math.sin(angle),fz=math.cos(angle),slip=0,spin=0,grip=1,unstable=mode=='unstable'}
    D.step(d,car,1/hz)
    assert(d.gas*d.brake==0)
  end
  return d
end
for _,hz in ipairs({30,60,120}) do
  local changed=0
  for v=24,38,2 do
    local fixed,loaded=drive(hz,v,'base'),drive(hz,v,'on')
    assert(loaded.practice and math.abs(loaded.constraintGain-1.25)<.00001)
    local b=B.new()
    B.response(b,loaded,1/hz)
    assert(b.recallSeconds==1/hz and b.gainSeconds==1/hz)
    b.n=5
    B.response(b,loaded,1/hz)
    assert(b.recallSeconds==1/hz)
    if math.abs(loaded.gas-fixed.gas)+math.abs(loaded.brake-fixed.brake)>.01 then changed=changed+1 end
    for _,mode in ipairs({'unstable','out'}) do
      local cold=drive(hz,v,mode)
      assert(not cold.practice)
      if mode=='unstable' then assert(cold.recovery and cold.gas==0)
      else assert(cold.constraintGain==1) end
    end
  end
  assert(changed>0)
  print('PASS controller '..hz..' Hz, changed pedals in '..changed..'/8 speed cases, suppressed on outlap and unstable state')
end
