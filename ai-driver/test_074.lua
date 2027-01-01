package.path='./AIDriver/?.lua;'..package.path
local Q=require('./test_queue')
local P=require('./protocol')
local function list(...)
  local a={}
  for _,k in ipairs({...}) do Q.toggle(a,k) end
  return a
end
assert(Q.summary(list(3,2,1)).order=='A → B2 → B1')
assert(Q.summary(list(2,2)).count==0)
local good={eligible=true,car='evo',track='z',focus=true,stopped=true,pit=true,gas=0,brake=0,ready=true}
local function step(q,dt,changes)
  return Q.step(q,dt,setmetatable(changes or {},{__index=good}))
end
local function new()
  return Q.new({1,2,3},true,'evo','z')
end
local a={result='完成',spec=P.modes[1],id=8,wear={},outcome='已保存 #8'}
local function parked()
  local q=new()
  assert(not Q.park(q,a,true))
  return q
end
for mask=1,127 do
  local l={}
  for i=1,7 do if math.floor(mask/2^(i-1))%2==1 then Q.toggle(l,i) end end
  local q=Q.new(l,false,'evo','z')
  l[1]=nil
  for j,i in ipairs(q.items) do
    local b={result='完成',spec=P.modes[i],id=8,wear={},outcome='已保存 #8',seed='8',pair='待另一组',retention='达标'}
    assert(not Q.condition(q,'profile','same',1,b))
    local done=Q.park(q,b,true)
    if j==#q.items then assert(done=='队列完成')
    else
      assert(not done and q.pos==j+1)
      assert(step(q,80,{focus=false})=='focus')
      if j%2==1 then
        assert(step(q,1,{menu=true})=='enter')
        assert(step(q,1,{menu=true})=='wait')
      end
      local launch=0
      for k=1,25 do
        local result=step(q,.1)
        if result=='launch' then launch=launch+1 break end
        assert(result=='wait')
      end
      assert(launch==1)
    end
  end
end
for _,bad in ipairs({{eligible=false},{gas=.08},{brake=.10},{pit=false},{stopped=false},{track='x'},{car='x'}}) do
  assert(not step(parked(),3,bad))
end
assert(Q.park(new(),a,false))
local q=parked()
assert(not step(q,21))
local function tail()
  local r=new()
  assert(not Q.park(r,a,true,.55))
  return r
end
for _,hz in ipairs({20,30,60,72,120,144}) do
  for _,frames in ipairs({1,2,4,8}) do
    q=tail()
    for i=1,frames do assert(step(q,1/hz,{brake=.550000012})=='release') end
    local done=false
    for i=1,3*hz do
      local intent=step(q,1/hz)
      if intent=='launch' then assert(i/hz>=.75 and q.elapsed>=2) done=true break end
      assert(intent=='wait')
    end
    assert(done)
  end
end
q=tail()
assert(step(q,.014,{brake=.55})=='release')
assert(step(q,.06,{brake=.25})=='release')
assert(not step(q,.014,{brake=.3}))
q=tail()
assert(step(q,.014,{brake=.55})=='release')
assert(step(q,.02)=='wait')
assert(not step(q,.01,{brake=.12}))
assert(not step(tail(),3.1,{brake=.55}))
assert(not step(tail(),.01,{gas=.1,brake=.55}))
assert(not step(tail(),.01,{stopped=false,brake=.55}))
q=tail()
assert(step(q,1,{brake=.55,menu=true})=='enter')
assert(step(q,.3,{brake=.55,menu=true})=='wait')
assert(step(q,1,{paused=true})=='wait')
assert(not step(q,.01,{brake=.2}))
print('PASS 24 brake-tail transitions, 14 ms replay, re-press, held pedals and motion veto')
for _,bad in ipairs({{disabled=true},{changed=true},{result='中断'},{wear={failed=true}},{outcome='样本不足'}}) do
  assert(Q.park(new(),setmetatable(bad,{__index=a}),true))
end
q=parked()
assert(Q.condition(q,'p','dry',1,{spec=P.modes[2],seed='6'}))
assert(not Q.condition(q,'p','dry',1,{spec=P.modes[2],seed='8'}))
assert(Q.condition(q,'p','rain',1,{spec=P.modes[3],seed='8'}))
print('PASS 127 queue combinations, order, seed, focus, failures and timeouts without session restart')

local function afterPark()
  local r=new()
  assert(not Q.park(r,a,true,.55,{x=2,z=3}))
  return r
end
local function sample(r,dt,speed,dx,brake,gas)
  return step(r,dt,{speed=speed,stopped=speed<.05,x=2+(dx or 0),z=3,brake=brake or 0,gas=gas or 0})
end
for _,hz in ipairs({20,30,60,72,120,144}) do
  for _,frames in ipairs({1,2,4,8}) do
    q=afterPark()
    for k=1,frames do assert(sample(q,1/hz,.157,.002)== 'settle' and q.still==0) end
    for k=1,3*hz do
      local result=sample(q,1/hz,0,.003)
      if result=='launch' then assert(q.elapsed>=2 and q.still>=.75) break end
      assert(result=='wait')
    end
    assert(q.phase=='run')
  end
end
-- 0.7.5.2: A #14 -> B1. Planar displacement was 0.1 mm at 39 ms.
q=afterPark()
assert(sample(q,0,.0977)=='settle')
assert(sample(q,.039,.515,.0001)=='settle')
assert(q.phase=='parked' and q.still==0 and q.elapsed==0)
assert(not sample(q,.01,.515,.121))
assert(not sample(afterPark(),.01,0/0))
assert(not sample(afterPark(),.01,math.huge))
for _,hz in ipairs({20,30,60,72,120,144}) do
  for _,peak in ipairs({.50,.515,1.8,4}) do
    q=afterPark()
    for k=1,hz do assert(sample(q,1/hz,peak*k/hz+.05,.0001)=='settle') end
    for k=1,hz*3 do
      local action=sample(q,1/hz,.01,.0001)
      if action=='launch' then assert(k>=2*hz-1 and q.still>=.75) break end
      assert(action=='wait')
    end
    assert(q.phase=='run')
  end
end
q=afterPark()
for k=1,39 do assert(sample(q,.1,.049,k*.002)=='wait' or q.still==0) end
assert(not sample(q,.2,.049,.105))
q=afterPark()
for k=1,8 do assert(sample(q,.1,0)=='wait') end
assert(not sample(q,.01,.15))
print('PASS #14 pit rebound, speed veto, creep and late movement')
assert(not sample(afterPark(),.016,.157,.13))
assert(not sample(afterPark(),.016,.157,0,0,.12))
assert(not sample(afterPark(),.016,.157,0,.7))
assert(not sample(afterPark(),.016,.01,.16))
q=afterPark()
assert(sample(q,.016,.157)=='settle')
assert(not sample(q,.016,.157,0,.1))
q=afterPark()
for k=1,5 do assert(sample(q,.1,.08)=='settle') end
assert(sample(q,.12,.08)=='settle')
assert(not sample(q,3.4,.08))
q=afterPark()
assert(sample(q,.7,0)=='wait')
assert(sample(q,.01,.157)=='settle')
print('PASS 24 bounded pit settling cases, gas, brake, displacement, continued or late movement')

q=parked()
for k=1,18 do assert(step(q,.1)=='wait') end
local elapsed=q.elapsed
assert(step(q,90,{paused=true,menu=true})=='wait')
assert(q.elapsed==elapsed and q.still==0 and not q.started)
for k=1,7 do assert(step(q,.1)=='wait') end
assert(step(q,.1)=='launch')
assert(not step(parked(),90,{paused=true,gas=.12}))
print('PASS pit pause freezes menu and timeout, resumes after fresh neutral interval')

local function background()
  local r=afterPark()
  r.armed,r.signature=true,'same'
  return r
end
local function tick(r,dt,changes)
  local s=changes or {}
  s.x,s.z,s.speed,s.focus=s.x or 2,3,0,false
  return step(r,dt,s)
end
assert(tick(afterPark(),.1)=='focus')
for _,hz in ipairs({5,10,20,30,60,72,120,144}) do
  q=background()
  assert(tick(q,90,{paused=true,menu=true})=='wait' and not q.started)
  for k=1,hz*3 do
    local action=tick(q,1/hz)
    if action=='launch' then assert(q.still>=.75 and q.elapsed>=2) break end
    assert(action=='wait')
  end
  assert(q.phase=='run')
end
for _,bad in ipairs({{eligible=false},{gas=.08},{brake=.1},{pit=false},{track='x'},{car='x'},{x=2.13}}) do
  q=background()
  assert(tick(q,.1)=='wait')
  assert(not tick(q,.1,bad))
end
print('PASS armed background queue 5-144 Hz, pause, intervention and identity guards')
