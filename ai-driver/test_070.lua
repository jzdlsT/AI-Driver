package.path='./AIDriver/?.lua;'..package.path
local A=require('./axle_budget')
local T=require('./tyre_state')
local D=require('./dashboard')
local B=require('./benchmark')
local a=A.new()
local function sample(i,v,g,b,rpm) A.observe(a,i*.05,v,3,rpm or v*40,g,b,10,0) end
for i=0,10 do sample(i,160-i*2,0,.5) end
assert(a.delta==nil and a.transfer>.6 and a.brakeError<0 and a.excess>0)
assert(A.release(a,5,6,10,.5)<5 and A.release(a,5,6,5,.5)==5)
local gas,stop=A.split(a,{drive='RWD'},.72,.8,.7)
assert(a.front>a.rear and gas==.8 and stop==.7)
local x,y=A.split(a,{drive='RWD'},.72,.8,.7,{status='soft',ratio=.55})
assert(y<stop and x<gas)
local front=A.split(a,{drive='FWD'},.72,.8,.7,{status='soft',ratio=.55})
assert(front>x)
A.clear(a)
for i=0,10 do sample(i,100+i,.8,0,4000+110*i) end
assert(a.surge>.2 and a.transfer<0)
local rear=A.split(a,{drive='RWD'},.75,.8,.7)
front=A.split(a,{drive='FWD'},.75,.8,.7)
assert(a.front<a.rear and front<rear and rear<.8)
A.observe(a,.6,110,4,4300,.6,0,10,0)
assert(a.conf==0 and a.surge==0)
A.observe(a,1.6,110,4,4300,.6,0,10,0)
assert(a.conf==0 and not a.front)
A.clear(a)
for i=0,10 do sample(i,160-i,0,.5,6500-i*160) end
local _,brake=A.split(a,{drive='RWD'},.66,.8,.72)
assert(a.drop>0 and brake<.72)
A.clear(a)
assert(A.pedal(a,.7,.4,.05,true)==.7)
A.pedal(a,.7,.5,.05,true)
A.pedal(a,.3,.4,.05,true)
assert(A.pedal(a,.65,.5,.05,true)<.65)
assert(A.pedal(a,.2,.5,.05,true)==.2 and A.pedal(a,1,.5,.05,true)==1)
assert(A.pedal(a,.6,.5,.05,false)==.6)

local t=T.new()
local function lap(v,s,valid,one)
  for i=0,680 do
    T.sample(t,i*.05,v,3,.54,0,one and i>90 and .12 or s)
  end
  return T.cross(t,valid~=false)
end
lap(144,.12) lap(144,.12) lap(144,.12)
assert(t.matched>=5 and t.mode=='base')
for _=1,4 do lap(125,.12) end
assert(not t.review and not t.suggest)
lap(125,.137,true,true)
assert(not t.review)
lap(125,.137) lap(125,.137)
assert(t.review and t.mode=='base')
lap(125,.137,false)
assert(t.weak==0 and not t.review)
lap(125,.137) lap(125,.137)
assert(lap(125,.137) and t.mode=='low' and t.suggest)
local b=B.new()
B.grip(b,t)
assert(b.changed and b.grip.low==1 and b.grip.pit==1)
lap(144,.12)
assert(t.mode=='low' and t.suggest and t.review)
assert(lap(144,.12) and t.mode=='base' and not t.suggest)
T.sample(t,1,100,2,.3,0,.2)
T.sample(t,2,100,2,.3,0,.2)
local _,_,valid=T.cross(t,true)
assert(not valid)
local db={}
local function storage(layout,key) db[key]=db[key] or layout return db[key] end
local base=D.open('main',storage,1)
local low=D.open('low070:main',storage,1)
local function push(bank,dv)
  for i=1,30 do D.step(bank,i*.1,72+i*dv,3,1,0,.02,nil,5,10,false,.1,1) end
  assert(bank.model.n>0)
end
push(base,2)
assert(D.save(base))
local n=base.model.n
D.checkpoint(base)
base.model.n=999
base.ffb.n=200
D.undo(base)
assert(base.model.n==n and base.ffb.n==0 and not base.model.prev)
push(low,1)
assert(D.save(low))
assert(db.main.model~=db['low070:main'].model)
assert(D.open('main',storage,1).model.n==n and D.open('low070:main',storage,1).model.n==low.model.n)
print('PASS axle transfer, signed brake residual, FWD/RWD, gear change, throttle, persistent loss, recovery, memory separation')
