-- Offline tests for counterfactual candidates, guard isolation and negative controls.
package.path='./AIDriver/?.lua;'..package.path
local C=require('./corner_response')
local P=require('./trial_actions')
local G=require('./gearbox')
local T=require('./trials')
local Z=require('./trial_zones')
local R=require('./response')
local Dash=require('./dashboard')
local function noop() end
local function near(a,b) assert(math.abs(a-b)<1e-6,tostring(a)..' '..tostring(b)) end
local function vehicle()
  return {steer=.18,condition=1,slip=1.25,beta=.08,error=2.1,lap=1,time=2,
    utilization=.65,stopping=12,brake=.5,gas=0,t={vehicle={thrust=5}}}
end
local d,c=vehicle(),{s=.45,v=20,spin=0,gear=2,rpm=5000,limiter=8000,gas=1,brake=0,count=6}
local m=C.new(1000,noop)
for lap=1,2 do
  d.lap=lap
  for i=1,12 do d.time=d.time+.04 C.observe(m,d,c,.04) end
  if lap==1 then assert(C.factor(m,450,20)<1) end
  d.time=d.time+4
end
assert(C.factor(m,450,20)<1)
near(C.factor(m,300,20),1)
local probe={kind='corner',step=.065,at=450,speed=20,key='corner-2-11'}
local protected=C.factor(m,450,20)
near(C.factor(m,450,20,probe),protected)
C.cross(m,true) C.cross(m,false) C.cross(m,true)
near(C.factor(m,450,20,probe),protected)
C.cross(m,true)
local relaxed=C.factor(m,450,20)
assert(relaxed>protected)
local eased,applied=C.factor(m,450,20,probe)
near(eased,relaxed+.04)
probe.applied=applied
C.confirm(m,probe)
near(C.factor(m,450,20),eased)
local clean=C.new(1000,noop)
d.beta,d.slip,d.error=0,.2,0
for i=1,80 do d.lap=i d.time=d.time+4 C.observe(clean,d,c,.05) end
near(C.factor(clean,450,20),1)
C.confirm(clean,{key='corner-2-10',step=.08,at=450,speed=20})
near(C.factor(clean,450,20),1.08)
near(C.factor(clean,450,50),1)
near(C.factor(C.new(1000,noop),450,20),1)
-- A 14% command can be compared to coasting, never erased globally.
local function trial(kind,step)
  return {kind=kind,x=0,gear=2,step=step,speed=20}
end
local function brake(z,b,reserve)
  return select(2,P.pedals(z,d,c,0,b,reserve,10))
end
near(brake(nil,.14,2),.14)
near(brake(trial('light',1),.14,2),0)
near(brake(trial('light',1),.14,-2),.14)
near(brake(trial('light',1),.55,2),.55)
assert(brake(trial('build',.25),.34,2)>.34)
assert(brake(trial('release',.25),.25,2)==.25)
local peak=trial('peak',.12) peak.x=10
assert(brake(peak,.50,2)<.50)
near(brake(peak,.50,-1),.50)
local z=trial('release',.25) z.x=16
assert(brake(z,.25,2)<.25)
d.locked=.2
near(brake(z,.25,2),.25)
d.locked=nil
z=trial('joint',.2) z.x=-2
assert(P.preview(z,.5)<.5 and brake(z,.34,2)>.34)
assert(P.pedals(trial('gas',1),d,c,.5,0,2,10)==.5) -- still braking
d.brake=0
assert(P.pedals(trial('gas',1),d,c,.5,0,2,10)==1)
c.spin=.15
assert(P.pedals(trial('gas',1),d,c,.5,0,2,10)==.5)
c.spin=0
-- Different measured torque curves should produce different proposals.
d.steer=0
c.rpm=7550
local function shift(current,higher)
  local model=R.new()
  for j=1,2 do
    model.cells[10200+j*2]={w=25,mean=current,m2=.1}
    model.cells[10300+j*2]={w=25,mean=higher,m2=.1}
  end
  d.trials={model=model}
  return P.up(trial('up',.025),d,c,.956)
end
assert(shift(5,7)<.956 and shift(7,5)>.956)
-- First gear remains an option when safe. Over-rev protection is unconditional.
c.v,c.lowerKmh,c.rpm,c.brake,c.gas=15,90,4200,.3,0
assert(G.step(vehicle(),c,.02)==-1)
local hold=vehicle() hold.probe=trial('down',1)
assert(G.step(hold,c,.02)==0)
c.v=25
assert(G.step(vehicle(),c,.02)==0)
local rows={}
for i=0,499 do
  rows[i+1]={time=i*.1,distance=i*2,speed=20,gear=2,brake=i==65 and .14 or 0,
    steer=i>=64 and i<=85 and .15 or i>=90 and i<=115 and -.2 or 0,gas=i>=64 and i<=115 and .2 or 1}
end
local picks=Z.pick(rows,1000,5,{})
assert(#picks==1 and picks[1].kind=='light' and picks[1].start+picks[1].span>250)
local t=T.new(1000,'unit',noop,{hints='gas-2-1,99,1;light-2-2,.12,4;'})
assert(not t.history['gas-2-1'] and t.history['light-2-2'].step==.12)
t.zones={{start=10,total=100,phase=1,key='a'},{start=420,total=50,phase=1,key='b'}}
T.invalidate(t,50)
assert(t.zones[1].cancelled and not t.zones[2].cancelled)
T.abort(t,'rescue') T.abort(t,'rescue')
assert(t.cooldown==2 and not t.ready)
T.cross(t,R.new(),true) assert(not t.ready)
T.cross(t,R.new(),true) assert(t.ready)
T.abort(t,'takeover') assert(t.disabled and not t.active and not t.model)
local db={}
local function storage(layout,key)
  db[key]=db[key] or layout
  return db[key]
end
local prior=R.new() prior.n=123
db['lab045:car:']={model=R.encode(prior)}
local b=Dash.open('lab050:car:',storage,1)
assert(b.model.n==123)
b.model.n=456 assert(Dash.save(b))
assert(R.decode(db['lab045:car:'].model).n==123)
assert(Dash.open('lab050:other:',storage,1).model.n==0)
-- Feed full laps through the real scheduler and timer. No simulator fixture.
local function stint(disrupt)
  local scores,store={},{}
  local session=T.new(1000,'example',function(msg)
    if msg:find('^score') then scores[#scores+1]=msg end
  end,store)
  local model=R.new()
  T.cross(session,model,false,4)
  local clock=0
  for lap=1,4 do
    for j=0,499 do
      local f={}
      for key,value in pairs(rows[j+1]) do f[key]=value end
      local active=session.active
      local candidate=lap==3 and j>65 and j<95
      clock=clock+(candidate and .095 or .1)
      f.time,f.status,f.heading,f.offset=clock,'ok',0,(disrupt and lap==3) and 1 or 0
      f.rpm,f.observedGas,f.observedBrake,f.limit,f.filter=5000,f.gas,f.brake,'-','-'
      if active and active.phase==2 then
        T.prepare(session,d,{s=j/500})
        if d.probe and j>=65 and j<=69 then
          f.brake=brake(d.probe,.14,2)
          assert(f.brake>.14)
          f.observedBrake=f.brake
        end
      end
      T.frame(session,f)
    end
    T.cross(session,model,true,4-lap)
    if lap==1 then
      assert(session.model and session.model~=model)
      model.n=71
      assert(session.model.n~=71)
    end
  end
  assert(#scores==1 and session.disabled,table.concat(scores))
  local resumed=T.new(1000,'example',function() end,store)
  assert(resumed.round==1 and #resumed.zones==0)
  for _,h in pairs(resumed.history) do assert(h.wins==0 and not h.adopted) end
  if disrupt then
    assert(scores[1]:find('decision=unknown reason=entry'),scores[1])
  else
    assert(scores[1]:find('decision=retest') and store.hints:find('build'),scores[1])
  end
end
stint(false)
stint(true)
print('PASS 050: local guards, mild braking, joint control, shift evidence, isolation and reset')
