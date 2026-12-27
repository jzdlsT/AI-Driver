-- Synthetic actuator and corner-exit cases. No simulator files.
package.path='./AIDriver/?.lua;'..package.path
local Z=require('./trial_zones')
local X=require('./exploration')
local T=require('./trials')
local R=require('./response')
local function rows()
  local a={}
  for i=0,399 do
    local turn=i>=85 and i<=112
    local g=turn and .4 or 1
    a[#a+1]={time=i*.05,distance=i*2,speed=40,gear=3,rpm=6000,drive=6,stop=10,drag=.5,
      gas=g,brake=0,steer=(i>=82 and i<=112) and .07 or 0,observedGas=g,observedBrake=0,status='ok',
      heading=0,offset=0,filter=turn and 'combined' or 'none',limit='balance',gasRoom=0,
      rawGas=1,baseGas=g,exitRoom=turn and .35 or 0}
  end
  return a
end
local a=rows()
local s=Z.pick(a,800,1,{},true)
assert(#s==1 and s[1].kind=='exit','model-limited exit missing')
local site=s[1]
for _,f in ipairs(a) do f.exitRoom=0 end
assert(#Z.pick(a,800,1,{},true)==0,'ordinary lift is different')
local Exit=require('./exit_response')
local Controls=require('./controls')
local C=require('./corner_response')
local L=require('./local_policy')
local P=require('./pit_exit')
local function stimulus(rate,more)
  local t={ready=true}
  for j=0,8 do
    local f={speed=40+rate*j*.05,drive=6,time=j*.05,gear=3,gas=.4,brake=0,
      steer=more and .02+j*.005 or .10-j*.005,status='ok',
      forwardX=math.cos(j*.01),forwardZ=math.sin(j*.01)}
    Exit.observe(t,f)
  end
  assert(math.abs(t.feedback.yaw-.2)<.0001)
  return t
end
local t=stimulus(3)
local z={kind='exit',speed=40,gear=3,x=25,step=.22,key='exit-3-4',at=170}
local d={trials=t,time=.41,gas=.4,steer=.06,thrust=6,previewScale=1,
  corner=C.new(800,function() end),probe=z,rawBrake=0}
local car={v=40,s=195/800,gear=3,spin=0,out=0,actualGas=.4}
local function apply()
  return Exit.apply(d,car,1,.4,10,z)
end
local raised=apply()
assert(raised>.4 and raised<1 and d.pedalTrial and d.gasTest=='exit')
assert(Exit.apply(d,car,1,.4,10,nil)==.4)
assert(Exit.apply(d,car,.5,.4,10,z)==.4)
assert(Exit.apply(d,car,1,.4,-1,z)==.4)
d.trials=stimulus(0)
assert(apply()<raised)
d.trials=stimulus(-3)
assert(apply()==.4)
d.trials=stimulus(3,true)
assert(apply()==.4)
d.trials=t
for _,k in ipairs({'dirty','merging','shift','finishing','locked','recovery','diverging','committed','wheelShock','beta','slip','rawBrake'}) do
  local value=d[k] d[k]=1 assert(apply()==.4,k) d[k]=value
end
for _,k in ipairs({'pit','out','override','assisted','spin','actualBrake','disconnected'}) do
  local value=car[k] car[k]=1 assert(apply()==.4,k) car[k]=value
end
t.paused=true assert(apply()==.4) t.paused=nil
d.time=.7 assert(apply()==.4) d.time=.41
Exit.observe(t,{interrupted=true})
assert(not t.feedback and apply()==.4)
d.trials=stimulus(3)
d.probe=nil
L.accept(d.corner,z)
local learned=assert(L.gas(d,car))
assert(Exit.apply(d,car,1,.4,10,learned)>.4 and d.gasTest=='exit-reuse')
d.trials.active=z
assert(not L.gas(d,car))
-- Stronger command cannot count when the actuator is absent or when
-- the original cap was never exceeded. Two different negative cases.
for _,mode in ipairs({'ok','lost','filtered','incompatible'}) do
  local b={}
  for i,f in ipairs(rows()) do if i>=58 and i<145 then b[#b+1]=f end end
  local exp={kind='exit',gear=3,phase=2,at=170,start=116,length=800,speed=40,used=true,frames={},baseline=b}
  for j=86,100 do
    local f=rows()[j]
    f.pedalTrial,f.gasTest,f.gas=true,'exit',.47
    if mode=='incompatible' then f.gear=2 end
    if mode=='filtered' then f.baseGas=.5 end
    if mode~='lost' then f.observedGas=.46 end
    exp.frames[#exp.frames+1]=f
  end
  X.effect(exp)
  assert(exp.effect.applied==(mode=='ok'),mode)
  if mode=='lost' then assert(exp.effect.cause=='no-response') end
  if mode=='filtered' then assert(exp.effect.cause=='filtered') end
end
-- Out-lap is optional and discovery-only. A pause or takeover clears it.
for _,mode in ipairs({'default','early','pause','takeover'}) do
  local session=T.new(800,'mock',function() end)
  session.early=mode~='default'
  for _,f in ipairs(rows()) do T.frame(session,f) end
  if mode=='pause' or mode=='takeover' then
    T.gate(session,mode,.05,false)
    assert(not session.feedback and not session.outlap)
    T.gate(session,nil,.05,false)
  end
  T.cross(session,R.new(),false,4)
  if mode=='early' then
    assert(#session.zones==1 and session.zones[1].phase==1 and not next(session.zones[1].passes))
  else assert(#session.zones==0) end
end
-- Deadline on a lost low request; clutch, TC, motion and feedback reset it.
local cmd={gas=.28,brake=0,clutch=1}
local state={time=2}
local receiver={gear=1,v=0,actualGas=0}
for _,k in ipairs({'assisted','disconnected','v','actualGas'}) do
  for i=1,5 do assert(not Controls.lost(state,receiver,cmd,.1)) end
  local v=receiver[k] receiver[k]=1
  assert(not Controls.lost(state,receiver,cmd,.1) and state.failTime==0)
  receiver[k]=v
end
for i=1,6 do assert(Controls.lost(state,receiver,cmd,.1)==(i==6)) end
local lane={n=40,p={}}
for i=0,39 do lane.p[i]={x=2*i,z=5,y=0,offset=5,freeLo=-7,freeHi=.3,ds=2} end
local c={s=.5,x=40,z=5,y=0,fx=1,fz=0,out=0}
local ref={x=40,z=0}
assert(P.joinable(lane,c,ref))
for k,v in pairs({out=1,y=5,z=5.5,fx=-1}) do
  local old=c[k] c[k]=v assert(not P.joinable(lane,c,ref),k) c[k]=old
end
assert(not P.joinable(lane,c,{x=40,z=-40}))
print('PASS 060 response, intervention, execution, isolation, low-demand loss and pit gates')
