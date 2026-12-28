-- Pure offline checks. No simulator, local sessions or input devices.
package.path='./AIDriver/?.lua;'..package.path
local L=require('./line_search')
local C=require('./corridor')
local Clock=require('./lap_clock')
local P=require('./practice')
local S=require('./pedal_search')
local T=require('./trials')
local R=require('./response')
local G=require('./corner_response')
local function log() end

local timed,clean=Clock.verdict(true,true,150294,true,true)
assert(timed and not clean)
assert(select(2,Clock.verdict(true,true,140000,true,false)))
assert(not Clock.verdict(true,false,123000,true,false))
assert(not Clock.verdict(false,true,123000,true,false))
assert(not Clock.verdict(true,true,0,true,false))

local m=P.new(2200,log)
local function rows(m)
  for i=0,m.n-1 do
    local a={start=i*2,finish=i*2+2,n=10,steer=1,need=i==18 and 8 or 2,
      vIn=27,vOut=27,g=5,b=0,gas=5,brake=0}
    for j=1,10 do L.sample(a,{offset=0,heading=0,left=-2,right=3}) end
    m.rows[i]=a
  end
end
rows(m)
m.round=6
L.cross(m,2)
assert(not m.route)
L.cross(m,3)
assert(m.route.i==18 and m.route.last==23 and L.locked(m,20))
local at=18.5*m.width
assert(L.shape(m,at)==0)
L.cross(m)
local y,k=L.shape(m,at)
assert(y>.5 and k<0 and L.shape(m,at+1.5*m.width)==0)
assert(math.abs(L.shape(m,at+.4*m.width)-L.shape(m,at-.4*m.width))<1e-9)
local function perturbed(shift,exit)
  m.rows[18].command=5
  m.rows[18].off=shift*10
  m.rows[18].finish=m.rows[18].finish-.15
  m.rows[23].vOut=exit
  L.cross(m)
  rows(m)
  L.cross(m)
end
perturbed(0,27)
assert(not m.paths[18]) -- requested change without realised movement
m.steps={}
L.cross(m) L.cross(m)
perturbed(.47,24)
assert(not m.paths[18]) -- cannot sacrifice the following exit
m.steps={}
L.cross(m) L.cross(m)
perturbed(.47,27)
assert(m.paths[18] and L.shape(m,at)>.5)
P.fail(m,at)
assert(L.shape(m,at)==0)
local pt={}
for j=0,19 do pt[j]={x=j*5,z=0,ds=5,freeLo=-3,freeHi=3} end
local d={trials={practice=m,ready=true},t={p=pt,n=20,length=2200,vehicle={}},
  error=2,steer=0,merging=true}
local c={v=33,fx=1,fz=0,out=0,grip=1,s=.25,gear=4}
C.aim(d,c,0,3,15,15,0)
assert(d.parallel and not d.merging and d.aimOffset>0)
m.searching=false
C.aim(d,c,0,3,15,15,0)
assert(d.aimOffset>0)
local policy=require('./local_policy')
local b={error=.5,aimOffset=.5,t=d.t,corner={length=2200,policies={}},
  probe={kind='line',at=c.s*2200+15,speed=33,step=4}}
local _,target=policy.aim(b,c,0,3,15,15,.5)
assert(target==3 and b.aimOffset==3 and b.probe.used)
pt[2].freeHi=.4
C.aim(d,c,0,3,15,15,0)
assert(d.merging and d.aimOffset<=.4)
pt[2].freeHi=3
d.dirty=true
C.aim(d,c,0,3,15,15,0)
assert(d.merging and not d.routeModel)

local g=G.new(2200,log)
g.history={{v=39,brake=.35,at=800,time=1,gas=0}}
G.observe(g,{time=6,lap=7,recovery={},ax052=6},{s=1000/2200,v=23,gear=3},.04)
assert(#g.approaches==1 and g.approaches[1].reach>200)
m=P.new(2200,log)
m.cells[14].base,m.cells[14].value,m.cells[14].pending=1.3,1.4,true
P.fail(m,1000,g.approaches)
assert(m.cells[14].base<1.3 and m.cells[14].watch==2 and not m.cells[5].hold)
rows(m)
P.cross(m)
assert(not m.cells[14].pending and m.cells[14].watch==1)
for _,legal in ipairs({true,false}) do
  local t=T.new(2200,'fixture',log)
  T.enablePractice(t)
  t.ready=true
  rows(t.practice)
  t.practice.index=25
  T.abort(t,'rescue')
  assert(t.closed and not t.closed[20])
  T.cross(t,R.new(),false,10,legal)
  assert((t.practice.cells[2].pending==true)==legal)
  assert(not t.practice.cells[24].pending and t.practice.cells[2].base==1)
end
m=P.new(2200,log)
local a=m.cells[10]
a.visits=3
assert(S.offer(a,{vIn=33,press=0,lifts=4,coasts=3,localGas=.1,need=.8,localBrake=0},.5))
d={trials={ready=true},t={length=2200},slip=.3,error=0,steer=.01,utilization=.4,brake=0}
c.s=10.5/40
local gas=S.apply(m,d,c,0,0,0,8)
assert(gas>0 and gas<.25)
d.committed=true
assert(S.apply(m,d,c,0,0,0,8)==0)
-- An eligible pressure window must still participate in load discovery.
m=P.new(2200,log)
m.support=.7
rows(m)
m.rows[5].press=6
m.cells[5].stalled=true
P.cross(m)
assert(not m.cells[5].probe and m.cells[5].pending)
print('PASS 064 rule verdict, interruption, local memory, corridor, three-pass paths, exit cost, coasting')
