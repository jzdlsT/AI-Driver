package.path='./AIDriver/?.lua;'..package.path
local C=require('./course')
local G=require('./group_search')
-- Four bends separated by powered straights, one with no usable data.
local m={n=16,grid={edge={},step=45,len=720,track={p={},n=16}},rows={},
  cells={},log=function() end,paths={},round=0}
local t=m.grid.track
for i=0,15 do
  m.grid.edge[i]=i*45
  local bend=i%4==2
  t.p[i]={k=bend and .012 or 0}
  m.cells[i]={}
  m.rows[i]={n=8,g=bend and 0 or 8,b=0,brake=0,steer=bend and 1 or 0,
    vIn=30,vOut=30,longest=45,duration=1.5,prefix=1.5,suffix=1.5,
    start=2*i,finish=2*i+1,need=1,badLine=i==6}
end
m.grid.edge[16]=720
for i=1,2 do G.cross(m,0,false) assert(not m.groups) end
G.cross(m,0,true)
assert(m.survey[1].n==2)
G.cross(m,0,false)
assert(m.groups and #m.groups==1 and m.groups[1].wrap)
local old=m.groups[1]
old.visits=3
for i=4,30 do G.cross(m,0,false) end
assert(m.survey[6].n==0 and m.covered==15)
for j=old.first,old.last do assert(j%16~=6) end
m.rows[6].badLine=false
for i=1,3 do G.cross(m,0,false) end
assert(#m.groups==4 and not m.survey)
local kept=false
for _,g in ipairs(m.groups) do if g==old then kept=true assert(g.visits==3) end end
assert(kept)
local a={v=30,entry=0,angle=0,time=10,exit=31,at=0,cmd=0,dot=0}
local b={v=30,entry=0,angle=0,time=9.99,exit=31,at=0,cmd=1,dot=1}
local function veto(reason)
  local result,_,_,_,cause,why=G.evaluate({a=a,b=b},a)
  assert(result==(reason and 'hold' or 'win') and why==reason and not cause)
end
veto('noise')
b.time,b.v=9.96,30.2 veto('entry')
b.v,b.exit=30,30 veto('exit')
b.exit,b.at=31,1 veto('position')
b.at=0 veto(nil)
print('PASS incomplete survey, closed gates, seam, late expansion, stable identity and vetoes')
local B=require('./axle_budget')
local T=require('./tyre_state')
local car=T.new()
local a=B.new()
local z={dt=.05,front=true,reopen=true,gas=.7,brake=0,out=.5,stop=0}
a.audit=z
B.account(car,a,.45,0)
assert(car.audited==0)
a.audit=z
B.account(car,a,.5,0)
B.account(car,a,.5,0)
assert(car.gTime==.05 and math.abs(car.gArea-.01)<1e-8 and car.reopenTime==.05)
a.audit={dt=.1,rear=true,soft=true,gas=0,brake=.7,out=0,stop=.6}
B.account(car,a,0,.6)
assert(car.bTime==.1 and math.abs(car.bArea-.01)<1e-8 and car.softTime==.1)
T.resetLap(car)
assert(car.bArea+car.gTime+car.audited==0)
print('PASS actuator override, once-only accounting, integral and lap reset')
