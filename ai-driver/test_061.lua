-- Deterministic offline fixtures, no vehicle or circuit-specific traces.
package.path='./AIDriver/?.lua;'..package.path
local Exit=require('./exit_response')
local Actions=require('./trial_actions')
local Repeat=require('./repeatability')
local X=require('./exploration')
local t={ready=true}
local function feed(start,steer,rate,rise,layout,brake)
  t.recent=nil
  for i=0,8 do
    local angle=rate*i*.055
    Exit.observe(t,{time=start+i*.055,forwardX=math.cos(angle),forwardZ=math.sin(angle),
      status='ok',speed=30-i*(brake and .25 or 0),gear=3,steer=steer,rpm=5000+rise*i,
      driveLayout=layout,brake=brake and .3-i*.012 or 0,gas=brake and 0 or .5,drive=6})
  end
  return t.feedback.axles
end
assert(not feed(0,.06,.16,0).ready)
for k=1,12 do feed(k,.06,.16,0) end
t.model={}
local normal=feed(13,.06,.16,0)
assert(normal.ready and normal.front<.1 and normal.rear<.1)
assert(feed(14,.06,.055,0).front>.5)
assert(feed(15,.06,.31,0).rear>.5)
assert(feed(16,.06,.16,80,'RWD').rear>.5)
assert(feed(17,.06,.16,80,'FWD').front>.5)
local a=feed(18,.06,.16,-40,'RWD',true)
assert(a.transfer>0 and a.ready)
local d={trials=t,time=18.45,steer=.06,brake=.21,previewScale=1,stopping=12}
local c={gear=3,actualBrake=.21,out=0}
local z={speed=30,x=4,kind='carry',gear=3,step=.28}
local function pedal() return select(2,Actions.pedals(z,d,c,0,.19,.8,7)) end
assert(pedal()<.17 and z.used)
d.entryDecel,d.available052=5,8
assert(pedal()==.19)
d.entryDecel=1
assert(select(2,Actions.pedals(z,d,c,0,.19,-.25,7))<.19)
assert(select(2,Actions.pedals(z,d,c,0,.19,-10,7))==.19)
for _,k in ipairs({'urgent','locked','dirty','shift','finishing','recovery','merging'}) do
  d[k]=true assert(pedal()==.19,k) d[k]=nil
end
t.paused=true assert(pedal()==.19) t.paused=false
d.time=19 assert(pedal()==.19)
d.time=19.45 feed(19,.06,.35,-40,'RWD',true) assert(pedal()==.19)
Exit.observe(t,{interrupted=true}) assert(not t.feedback)
local h={}
z.at,z.key,z.length=300,'carry-3-8',2000
local function score(i,gain,drift,adv)
  local function pass(offset,speed)
    return {entry={time=400*i+offset,speed=speed,gear=3,offset=0,heading=0},
      exit={time=400*i+offset+8},seconds=8,span=220,start=260}
  end
  local a,b,c1=pass(0,30),pass(200,30),pass(100,30+(adv or 0))
  b.seconds=8+(drift or 0)
  local r={attempts={a,c1,b},gain=gain,decision='unresolved'}
  Repeat.check(h,z,r)
  return r.decision
end
assert(score(0,.010)=='unresolved')
z.effect={applied=true}
assert(score(1,.001)=='unresolved')
assert(score(2,.010,.025)=='unresolved')
assert(score(3,.010,0,.25)=='unresolved')
assert(score(4,.010)=='recheck')
assert(score(4,.010)=='unresolved' and not h.small)
assert(score(5,.010)=='recheck')
assert(score(6,-.010)=='unresolved' and not h.small)
assert(score(7,.010)=='recheck' and score(8,.011)=='recheck' and score(9,.009)=='confirmed')
assert(not h.small)
local function trace(pressure)
  local frames={}
  for j=0,20 do frames[#frames+1]={time=j*.05,distance=290+j*1.5,brake=pressure,
    gear=3,gas=0,observedBrake=pressure,pedalTrial=true} end
  return frames
end
z.start,z.phase,z.baseline,z.frames=290,2,trace(.21),trace(.17)
X.effect(z) assert(z.effect.applied)
z.baseline=trace(.17) X.effect(z) assert(not z.effect.applied)
z.baseline=trace(.21)
for _,f in ipairs(z.frames) do f.observedBrake=.21 end
X.effect(z) assert(not z.effect.applied and z.effect.cause=='no-response')
z.baseline,z.frames=trace(.21),trace(.21)
z.frames[9].brake,z.frames[9].observedBrake=.08,.08
X.effect(z) assert(not z.effect.applied)
-- Force known outcomes through the real lap gate, adoption and reuse.
local T=require('./trials')
local C=require('./corner_response')
local Local=require('./local_policy')
local noop=function() end
local run=T.new(2000,'fixture',noop,{})
run.ready,run.corner=true,C.new(2000,noop)
local key='carry-3-8'
run.history[key]={step=.28,wins=0,visits=0}
for i=1,3 do
  local function pass(idx)
    local action=idx==2 and 'trial' or 'reference'
    local at=i*300+idx*80
    local seconds=idx==2 and 7.99 or 8
    local function gate(tm) return {time=tm,speed=30,gear=3,offset=0,heading=0} end
    return {{context='same',action=action,start=260,span=220,seconds=seconds,entry=gate(at),exit=gate(at+seconds)}}
  end
  run.zones={{kind='carry',speed=30,key=key,at=300,phase=4,gear=3,step=.28,
    effect={applied=true},passes={pass(1),pass(2),pass(3)}}}
  T.cross(run,nil,true,2)
  assert((run.corner.policies[key]~=nil)==(i==3))
  if i<3 then assert(run.history[key].step==.28) end
end
local reuse={corner=run.corner,trials=run,rawBrake=.19}
local car={s=.15,v=30,gear=3}
assert(Local.gas(reuse,car).kind=='carry' and not Local.gear(reuse,car))
T.gate(run,'camera',.1,true)
assert(not Local.gas(reuse,car))
local fresh=T.new(2000,'fixture',noop,run.store)
assert(not fresh.history[key].small and not fresh.history[key].adopted)
print('061 axle, carry, evidence and repeatability checks passed')
