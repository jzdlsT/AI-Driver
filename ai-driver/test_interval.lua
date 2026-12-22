local E=dofile('experiments/interval.lua')
local zone={length=1000,start=980,span=40,maxGap=1.5,maxRate=60}
local tol={speed=.5,heading=.02,offset=.25,drift=.25,resolution=.015}
local function pass(t,action,first,second)
  local p={action=action,context='same-session/condition/setup/line',outcome='ok',frames={}}
  -- Endpoints halfway between samples, timing line between entry and exit.
  for i,d in ipairs({970,990,0,10,30}) do
    p.frames[i]={distance=d,time=t+({-first/2,first/2,first,first+second/2,
       first+1.5*second})[i],speed=20,offset=0,heading=0,gear=3,status='ok'}
  end
  return p
end
local function measure(p) return E.measure(zone,p) end
local a=measure(pass(1,'base',1,1))
local b=measure(pass(41,'base',1,1))
local function test(p,decision,reason)
  local r=E.compare(a,measure(p),b,tol)
  assert(r.decision==decision and r.reason==reason,
    tostring(r.decision)..' '..tostring(r.reason))
  return r
end
assert(a.seconds==2 and a.entry.time==1 and a.exit.time==3)
test(pass(11,'later',.8,1.4),'slower') -- initial gain, downstream loss
test(pass(11,'later',1.1,.7),'retest')
test(pass(11,'later',.99,1),'unresolved')
test(pass(11,'base',1,1),'unknown','actions')
test(pass(51,'other',1,1),'unknown','order')
local p=pass(11,'later',.8,1)
p.context='different-tyre'
test(p,'unknown','mismatch')
p.context=a.context
for _,s in ipairs({'takeover','paused','frozen','recovery','gap'}) do
  p.frames[3].status=s
  test(p,'unknown',s)
end
p.frames[3].status='ok'
for _,s in ipairs({'spin','rescue','invalid-lap'}) do
  p.outcome=s
  local r=test(p,'failed',s)
  assert(not r.gain and r.attempts[2].lossSeconds==nil)
end
p.lossSeconds=4.2
assert(test(p,'failed','invalid-lap').attempts[2].lossSeconds==4.2)
p.outcome='ok'
p.frames[5].speed=16
test(p,'unknown','extend-window')
p.frames[5].speed=20
p.frames[1].gear=2
test(p,'unknown','entry')
p.frames[1].gear=3
p.frames[2].heading=.1
test(p,'unknown','entry')
p.frames[2].heading=0
p.frames[3].speed=0/0
test(p,'unknown','missing')
p.frames[3].speed=20
p.frames[3].distance=989
test(p,'unknown','discontinuity')
p.frames[3].distance=600
test(p,'unknown','discontinuity')
p.frames[3].distance=0
p.frames[3].time=p.frames[2].time
test(p,'unknown','clock-gap')
p.frames[3].time=15
test(p,'unknown','clock-gap')
p=pass(11,'later',1,1)
p.frames[5]=nil
test(p,'unknown','incomplete')
b=measure(pass(41,'base',1,1.4))
test(pass(11,'other',1,1),'unknown','drift')
b=measure(pass(41,'base',1,1.2))
local r=test(pass(11,'later',.8,.8),'retest')
assert(math.abs(r.reference-2.05)<1e-8)
b=measure(p)
test(pass(11,'other',1,1),'unknown','reference-incomplete')
print('PASS interval: wrapped gates, downstream effects, drift, controls, failure accounting')
