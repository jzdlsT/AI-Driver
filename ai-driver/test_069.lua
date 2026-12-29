package.path='./AIDriver/?.lua;'..package.path
local P=require('./practice')
local G=require('./group_search')
local B=require('./benchmark')
local t={n=1290,length=2580,p={}}
for j=0,t.n-1 do t.p[j]={freeLo=-2,freeHi=2,k=0} end

-- Six independent sections, one crossing the beam. Give one ordinary
-- section a large priority to check that it cannot monopolize every slot.
local function setup()
  local b=B.new()
  local m=P.new(t.length,function(s) B.note(b,s) end,t)
  assert(m.n==30)
  m.round,m.groups=4,{}
  for j=0,5 do
    local i=j*5+1
    m.groups[j+1]={first=i,last=i+4,id=i,wrap=j==5,visits=0,age=0,
      anchors={{first=i+1,last=i+2,sign=1,peak=i+2}},span=430,start=m.grid.edge[i]}
  end
  B.note(b,'course groups=6 detail=30')
  return m,b
end
local function pass(m,remain)
  local lap=m.round
  for i=0,m.n-1 do
    local e=m.grid.edge
    for k=0,11 do
      local x=e[i]+(k+.5)*86/12
      local y=G.shape(m,x)
      P.sample(m,{distance=x,time=lap*129+x/20,speed=20,offset=y,lineOffset=y,
        steer=.01,gas=i==2 and .1 or 1,observedGas=1,brake=0,observedBrake=0,
        left=2,right=2,heading=0})
    end
    if i==2 then m.rows[i].need=1200 end
  end
  G.cross(m,remain)
  m.index,m.tail,m.rows=nil,m.rows,{}
end
local m,b=setup()
for k=35,0,-1 do pass(m,k) end
assert(not m.route and b.started==6 and b.compared==6 and b.shapes==4)
assert(b.pairs==12 and b.seam==2 and b.adopted==0 and not next(m.paths))
B.save(b)
assert(b.rows:find('已试 / 总弯组|6 / 6') and b.rows:find('可比弯组 / 形状数|6 / 4'))
local short,s=setup()
pass(short,4)
assert(not short.route and s.started==0)
local limited,v=setup()
limited.round=3
pass(limited,11)
pass(limited,10)
assert(limited.route.group.wrap)
G.cancel(limited)
assert(v.aborted==1 and v.seam==0)
local guarded=setup()
guarded.round=3
pass(guarded,11)
guarded.cells[0].watch=1
pass(guarded,10)
assert(guarded.route and not guarded.route.group.wrap)

-- Repeated non-executions never establish a grip limit. A changed command
-- with no matching feedback is recorded separately from an idle proposal.
local k,stats=setup()
k.groups=nil
k.round=0
local function detail(idx)
  for i=0,k.n-1 do
    k.rows[i]={n=10,start=i,finish=i+1,g=5,b=0,gas=5,brake=0,need=5,
      first=0,steer=0,vIn=20,vOut=20}
  end
  if idx>1 then
    k.cells[1].used,k.cells[5].used=true,true
    k.rows[2].gas=6
  end
  k.rows[k.n-1]=nil -- one missing gate keeps the course survey open
  P.cross(k,15)
end
detail(1) detail(2) detail(3)
assert(stats.idle>0 and stats.flat>0 and stats.mismatch>0)
detail(4) detail(5) detail(6)
assert(k.cells[9].defer and not k.cells[9].bad and k.cells[9].base==1)
assert(not k.cells[1].defer and not k.cells[5].defer)
detail(7)
assert(stats.deferred>0 and not k.cells[9].pending)
detail(8)
assert(k.searching and k.cells[9].pending and not k.cells[9].bad)
print('PASS six groups, seam, four shapes, budget, exclusion and local retry')
