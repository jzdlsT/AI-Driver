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
local good={eligible=true,car='evo',track='z',focus=true,stopped=true,pit=true,fresh=true,ready=true}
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
for mask=1,63 do
  local l={}
  for i=1,6 do if math.floor(mask/2^(i-1))%2==1 then Q.toggle(l,i) end end
  local q=Q.new(l,false,'evo','z')
  l[1]=nil
  for j,i in ipairs(q.items) do
    local b={result='完成',spec=P.modes[i],id=8,wear={},outcome='已保存 #8',seed='8',pair='待另一组'}
    assert(not Q.condition(q,'profile','same',1,b))
    local done=Q.park(q,b,true)
    if j==#q.items then assert(done=='队列完成')
    else
      assert(not done and q.pos==j+1)
      assert(step(q,80,{focus=false})=='focus')
      assert(step(q,2)=='restart')
      assert(step(q,.01)=='wait')
      assert(not Q.session(q,true))
      assert(step(q,1,{menu=true})=='enter')
      assert(step(q,1,{menu=true})=='wait')
      assert(step(q,1,{fresh=false})=='wait')
      for k=1,5 do assert(step(q,.1)=='wait') end
      assert(step(q,.1)=='launch')
    end
  end
end
for _,bad in ipairs({{eligible=false},{input=true},{pit=false},{stopped=false},{track='x'},{car='x'}}) do
  assert(not step(parked(),3,bad))
end
assert(Q.park(new(),a,false))
local q=parked()
assert(Q.session(q,true))
assert(step(q,2)=='restart' and Q.session(q,false))
assert(not step(q,21))
for _,bad in ipairs({{disabled=true},{changed=true},{result='中断'},{wear={failed=true}},{outcome='样本不足'}}) do
  assert(Q.park(new(),setmetatable(bad,{__index=a}),true))
end
q=parked()
assert(Q.condition(q,'p','dry',1,{spec=P.modes[2],seed='6'}))
assert(not Q.condition(q,'p','dry',1,{spec=P.modes[2],seed='8'}))
assert(Q.condition(q,'p','rain',1,{spec=P.modes[3],seed='8'}))
print('PASS 63 queue combinations, order, seed, focus, failures, callback and timeouts')
