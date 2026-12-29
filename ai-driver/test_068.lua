package.path='./AIDriver/?.lua;'..package.path
local P=require('./practice')
local C=require('./course')
local G=require('./group_search')
local L=require('./line_search')
local t={n=600,length=1200,p={}}
for i=0,t.n-1 do
  local x=i*2
  local k=x>=200 and x<290 and .010 or x>=315 and x<390 and -.018
    or x>=820 and x<955 and .012 or 0
  t.p[i]={k=k,freeLo=-3,freeHi=3}
end
local function fill(m,delta)
  m.lap=(m.lap or 0)+1
  m.index=nil
  local e=m.grid.edge
  for i=0,m.n-1 do
    for j=0,19 do
      local x=e[i]+(j+.5)/20*(e[i+1]-e[i])
      local steer=t.p[math.floor(x/2)].k*10
      local gas=steer==0 and 1 or .45
      local y=L.shape(m,x)
      P.sample(m,{distance=x,time=m.lap*60+x/20,speed=20,offset=y,lineOffset=y,
        steer=steer,gas=gas,observedGas=gas,brake=0,observedBrake=0,left=3,right=3,heading=0})
    end
  end
  local z=m.route
  if delta and z and z.phase==2 and (not z.group.wrap or z.tail) then
    local a=m.rows[z.group.last%m.n]
    a.finish=a.finish+delta
  end
end
local function cross(m,left)
  G.cross(m,left)
  m.tail,m.rows=m.rows,{}
end
local function setup(wrap,book)
  local m=P.new(t.length,function() end,t,book)
  for i=1,4 do fill(m) cross(m,30) end
  assert(#m.groups==2 and #m.groups[1].anchors==2 and m.groups[2].wrap)
  assert(not m.route and C.x(m,1200)==0 and C.x(m,-1)>m.n-1)
  assert(m.grid.edge[1]>m.grid.edge[6]-m.grid.edge[5])
  local g=m.groups[wrap and 2 or 1]
  m.groups={g}
  m.cells[g.first].pending=true
  fill(m) cross(m,30)
  assert(m.route and not m.cells[g.first].pending and L.locked(m,g.first))
  return m,g
end
for _,wrap in ipairs({false,true}) do
  local book={groups=''}
  local m,g=setup(wrap,book)
  local n=wrap and 10 or 5
  local id=m.route.path.variant
  for pass=1,n do
    assert(not g.accepted)
    fill(m,-.15)
    cross(m,n-pass)
    if wrap and pass==1 then assert(m.route.phase==1 and m.route.tail) end
  end
  assert(g.accepted and book.groups~='' and not m.route)
  local resumed,h=setup(wrap,book)
  assert(h.hint==id and not h.accepted and not next(resumed.paths) and resumed.route.count==0)
  P.abort(resumed)
  assert(not resumed.route and book.groups~='')
  local outside=(g.last+4)%m.n
  P.fail(m,m.grid.edge[outside]+1)
  assert(g.accepted and m.paths[g.first])
  P.fail(m,g.start+2)
  assert(not g.accepted and not next(m.paths))
end
local m,g=setup(false)
for i=1,5 do
  fill(m,i==2 and .2 or -.2)
  cross(m,5-i)
  if i==3 then assert(m.route.count==1 and m.route.phase==2) end
end
assert(not next(m.paths) and g.recheck)
local a={v=30,entry=0,angle=0,time=10,dot=0,cmd=0,exit=35,at=0}
local b={v=30,entry=0,angle=0,time=9.9,dot=1,cmd=1,exit=31,at=0}
local z={a=a,b=b}
assert(G.evaluate(z,a)=='hold')
b.exit,b.dot=35,0
assert(G.evaluate(z,a)=='unobserved')
b.dot,b.v=1,32
assert(G.evaluate(z,a)=='unmatched')
b.v=30
assert(G.evaluate(z,a)=='win')
z.pedal={}
assert(G.evaluate(z,a)=='unobserved')
b.used,b.pedal,a.pedal=true,.65,.60
assert(G.evaluate(z,a)=='win')

-- A pinched point may restrict a lobe, never the entire complex.
t.p[119].freeLo,t.p[119].freeHi=0,0
local path=assert(G.makePath(m,g,1))
m.route={phase=2,path=path,group=g}
local biggest=0
for i=0,1199 do
  local y,k=L.shape(m,i)
  if i==238 then assert(math.abs(y)<1e-8) end
  assert(math.abs(y)<=3 and k==k and L.shape(m,i,true)==0)
  biggest=math.max(biggest,math.abs(y))
end
assert(biggest>.08)
-- A real following straight, with a new pass on the other side of the stripe.
local u,h=setup(true)
fill(u) cross(u,25)
assert(u.route.tail)
P.abort(u)
assert(not u.route and not u.tail)
-- A proposed bend which straddles the timing beam must appear in preview
-- before the beam, then at the same place in the actual next lap.
local seam={first=m.n-3,last=m.n+2,start=m.grid.edge[m.n-3],wrap=true,
  anchors={{first=m.n-2,last=m.n+1,peak=m.n,sign=1}}}
seam.span=t.length-seam.start+m.grid.edge[3]
m.route={phase=2,path=assert(G.makePath(m,seam,3)),group=seam}
local preview=L.shape(m,30,false,true)
assert(math.abs(preview)>.02 and L.shape(m,30)==0)
m.route.tail={}
assert(L.shape(m,30)==preview and L.shape(m,30,false,true)==0)
print('0.6.8 linked groups, delayed exit, evidence, retest and seam passed')
