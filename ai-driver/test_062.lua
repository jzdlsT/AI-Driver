-- No AC session, track files or saved records.
package.path='./AIDriver/?.lua;'..package.path
local P=require('./practice')
local T=require('./trials')
local R=require('./response')
local notes={}
local function log(s) notes[#notes+1]=s end
local function pass(m,v,gas,actual,touch)
  for i=0,9 do
    for j=1,10 do
      P.sample(m,{time=55*(i+j/11)/v,distance=55*(i+j/11),speed=v,gas=gas,brake=0,
        observedGas=actual,observedBrake=0,steer=.12})
    end
    if touch then P.touch(m,55*(i+.5)) end
  end
  P.cross(m)
end
local m=P.new(550,log)
pass(m,25,.3,.3)
assert(m.cells[0].pending and not m.cells[9].pending)
assert(P.factor(m,-10)==P.factor(m,540) and P.factor(m,0)==P.factor(m,550))
assert(P.factor(m,20)>P.factor(m,20,true))
pass(m,27,.5,.3,true)
assert(m.cells[0].base==1 and notes[#notes]:find('observed=0 '))
assert(m.cells[9].pending)
pass(m,28,.6,.6,true)
assert(m.cells[0].base>1 and m.cells[9].base==1)
pass(m,29,.7,.7,true)
assert(m.cells[9].base>1)
local other=m.cells[5].base
local old=m.cells[0].value
P.fail(m,0)
assert(m.cells[0].bad==old and m.cells[0].value<old and m.cells[9].bad)
assert(m.cells[5].base==other and other>1)
P.abort(m)
assert(not m.cells[5].pending and m.cells[5].value==other and not m.tail)
pass(m,25,.3,.3)
pass(m,25,.3,.3)
assert(m.cells[0].value<old and m.cells[0].value>m.cells[0].base)
local off=P.new(550,log)
pass(off,25,.3,.3)
pass(off,30,.8,.8,false)
assert(off.cells[0].base==1)
local t=T.new(550,'synthetic',log)
T.enablePractice(t)
T.cross(t,R.new(),false,10)
pass(t.practice,25,.3,.3)
T.gate(t,'camera',.05,true)
assert(t.paused and not t.ready and not t.practice.cells[0].pending)
T.gate(t,nil,.05,true)
T.cross(t,R.new(),false,8)
T.cross(t,R.new(),false,7)
assert(t.ready and t.faults==0 and not t.cooldown)
T.abort(t,'takeover')
assert(t.disabled)
print('PASS 062 execution, seam, rejection, bracket, local rollback, pause, invalid lap, handover')
