-- No sample files. Use synthetic measurements and the live scheduler.
package.path='./AIDriver/?.lua;'..package.path
local T=require('./trials')
local X=require('./exploration')
local R=require('./response')
local P=require('./trial_actions')
local C=require('./corner_response')
local function sample(j)
  local lift=j>=80 and j<100
  return {time=j*.05,distance=j*2,speed=40,drive=6,stop=11,drag=1,gear=3,
    steer=.01,gas=lift and 0 or 1,brake=0,observedGas=lift and 0 or 1,
    observedBrake=0,heading=0,offset=0,rpm=5000,status='ok',filter='none',
    limit=lift and 'coast' or 'power'}
end

-- Prediction error changes the next experiment. The old model must not
-- survive a new activation, nor bridge a data gap or a gear change.
local function drift(slope)
  local m=X.new()
  local first,last
  for k=0,12 do
    for i=0,8 do
      local f=sample(i)
      f.time=f.time+k
      f.speed=41+slope*i*.05
      X.observe(m,f)
      first=first or f.forecast
      last=f.forecast
    end
    X.observe(m,{interrupted=true})
  end
  assert(m.samples==13 and last.uncertainty<first.uncertainty)
  return last.accel
end
assert(drift(4)>drift(1)+1.5)
local gap=X.new()
for j=1,7 do X.observe(gap,sample(j)) end
local shift=sample(8) shift.gear=4
X.observe(gap,shift) X.observe(gap,sample(40))
assert(gap.samples==0)
local function pilot()
  return {brake=0,thrust=6,utilization=.6,previewScale=1,need052=0,error=0,beta=0}
end
local z={kind='gas',x=0,speed=40,gear=3,step=.25}
local car={gear=3,spin=0,out=0}
local raised=P.pedals(z,pilot(),car,0,0,.6,8)
assert(raised>0 and raised<.25)
for _,k in ipairs({'shift','locked','dirty','resumeTime','finishing','gap','merging','committed','release','brake','rawBrake','utilization','recovery'}) do
  local d=pilot() d[k]=1
  assert(P.pedals(z,d,car,0,0,.6,8)==0,k)
end
for _,k in ipairs({'override','assisted','pit','disconnected','actualBrake','spin','out'}) do
  car[k]=1
  assert(P.pedals(z,pilot(),car,0,0,.6,8)==0,k)
  car[k]=nil
end
car.spin,car.out=0,0
assert(P.pedals(z,pilot(),car,0,0,-.1,8)==0)
assert(P.pedals(z,pilot(),car,0,.1,.6,8)==0)

local function attempt(n,why)
  local m=R.new()
  local t=T.new(1000,'synthetic',function() end)
  t.corner=C.new(1000,function() end)
  T.cross(t,m,false,5)
  for j=0,n do T.frame(t,sample(j)) end
  T.abort(t,why)
  assert(not t.short.pending and t.short.samples>0 and #t.rows==0 and not t.active)
  assert(not next(t.corner.policies))
  return t,m
end
local Z=require('./trial_zones')
local closed={}
for j=0,250 do
  local f=sample(j)
  f.gasRoom=0
  closed[#closed+1]=f
end
assert(#Z.pick(closed,1000,1,{},true)==0)
for j=84,92 do closed[j].gasRoom=.15 end
local opening=Z.pick(closed,1000,1,{},true)
assert(#opening==1 and opening[1].at==closed[81].distance)
local short=attempt(117,'rescue')
assert(not short.prefix)
local broken=attempt(250,'clock-gap')
assert(not broken.prefix)
local takeover=attempt(250,'takeover')
assert(takeover.disabled and not takeover.prefix)
local function rollout(blocked)
  local t,m=attempt(250,'rescue')
  assert(t.prefix and t.short.partial==1)
  T.cross(t,m,false,4)
  local site=t.zones[1]
  assert(site.kind=='gas' and site.phase==1 and not next(site.passes))
  local logs,signature={},{}
  t.log=function(msg) if not msg:find('^F ') then logs[#logs+1]=msg end end
  local elapsed=20
  for lap=1,3 do
    for j=0,499 do
      local f=sample(j)
      local d=pilot()
      car.s=j/500
      T.prepare(t,d,car)
      local proposed=P.pedals(d.probe,d,car,f.gas,0,.6,8)
      -- A missing actuator response must not be credited, even with
      -- artificially favourable timing.
      signature[#signature+1]=string.format('%.8g',proposed)
      f.gas=proposed
      if not blocked then f.observedGas=proposed end
      elapsed=elapsed+((lap==2 and j>=80 and j<100) and .047 or .05)
      -- Keep acquisition frequency within the real scheduler contract.
      f.time=elapsed
      T.frame(t,f)
    end
    T.cross(t,m,true,3-lap)
  end
  local report=table.concat(logs,'\n')
  assert(t.short.attempts==1,report)
  if blocked then
    assert(t.short.blocked==1 and t.short.executed==0 and report:find('reason=inactive'),report)
  else
    assert(t.short.executed==1 and report:find('decision=retest'),report)
  end
  assert(not next(t.corner.policies))
  local bins={}
  for key,r in pairs(t.short.bins) do
    bins[#bins+1]=table.concat({key,r.res.n,r.res.mean,r.res.m2},',')
  end
  table.sort(bins)
  return report..table.concat(signature,'|')..table.concat(bins,'|')
end
local good=rollout(false)
assert(rollout(true)~=good)
local oldIO,oldAC=io,ac
local function forbidden() error('external input') end
io={open=forbidden,load=forbidden}
ac=setmetatable({humanLap={gas=1,brake=.8}}, {__index=forbidden})
assert(rollout(false)==good)
io,ac=oldIO,oldAC
-- A downstream guard cancels the test but cannot blame an earlier maneuver.
local t=T.new(1000,'mock',function() end)
local h={step=.2,wins=0,visits=0}
local far={phase=2,kind='line',key='line-1-1',start=100,total=350,used=true,
  frames={},travel=240,lead=80,speed=40}
t.active,t.zones,t.history[far.key]=far,{far},h
T.invalidate(t,340)
assert(far.cancelled and not t.active and h.step==.2 and h.visits==0)
-- One actual pedal spike alone is insufficient.
local spike={kind='gas',gear=3,phase=2,at=160,start=105,length=1000,speed=40,
  used=true,frames={},baseline={}}
for j=80,89 do
  local f=sample(j)
  f.gas=.2
  f.observedGas=j==84 and .9 or 0
  spike.frames[#spike.frames+1]=f
  spike.baseline[#spike.baseline+1]=sample(j)
end
X.effect(spike)
assert(not spike.effect.applied and spike.effect.cause=='no-response')
print('PASS 053 forecast, zero coast, pre-failure discovery, isolation and actuator negatives')
