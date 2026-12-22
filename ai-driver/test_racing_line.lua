-- No AC/CSP globals or installed tracks are needed for these contract tests.
package.path='./AIDriver/?.lua;'..package.path
local R=require('./racing_line')
local S=require('./speed_plan')
local D=require('driver')
assert(not ac and not ui)
local pi=math.pi
local function circle(r,left,right)
  return function(s)
    return r*math.cos(2*pi*s),r*math.sin(2*pi*s),left,right,2
  end
end
local function build(sample,half)
  return R.build(240*pi,sample,{halfWidth=half or 1,edgeReserve=1.4,thrust=6.5,top=85},S.plan)
end
local sample=circle(120,6,6)
local a=build(sample)
assert(a.line.candidates==3 and a.line.mean>2 and a.line.margin>=1.399)
local wide=build(sample,1.4)
assert(wide.line.peak<a.line.peak and wide.line.id~=a.line.id)
-- Re-express exactly the same physical boundaries around a shifted survey.
local b=build(circle(122,4,8))
local again=build(sample)
for i=0,a.n-1 do
  local p,q=a.p[i],b.p[i]
  assert(math.abs(p.x-q.x)<.02 and math.abs(p.z-q.z)<.02)
  assert(p.offset>0 and p.offset<=3.6001 and p.y==2)
  assert(p.ds>1.6 and p.ds<1.9 and p.k>0 and p.v>0)
  assert(p.x==again.p[i].x and p.z==again.p[i].z)
end
assert(a.line.id==again.line.id)
local open=R.build(240*pi,sample,{halfWidth=1,edgeReserve=.45},S.plan)
assert(open.line.peak>a.line.peak and open.line.margin>=.45)
S.noteIncident(open,.51)
S.plan(open,.92)
assert(open.p[math.floor(open.n*.51)].risk==.5 and open.p[0].risk==0)
for i=1,3 do S.cleanLap(open) end
assert(next(open.practice)==nil)
for _,invalid in ipairs({circle(120,0,6),circle(120,1,1),circle(120,0/0,6),
    function(s) if s>.97 then return 0,0,6,6 end return sample(s) end}) do
  assert(not pcall(build,invalid),'Invalid boundary data accepted')
end
-- A drop-in geometry module can replace R without changing control logic.
local alt={build=function(length,provider,car,plan)
  assert(provider==sample and plan==D.plan and car.halfWidth==1)
  return a
end}
assert(D.build(240*pi,sample,{halfWidth=1},alt)==a)
local state=D.new(a,.92)
local p,q=a.p[0],a.p[1]
D.step(state,{x=p.x,z=p.z,fx=(q.x-p.x)/p.ds,fz=(q.z-p.z)/p.ds,
  v=15,s=0,grip=1,slip=0,spin=0,out=0},.02)
assert(state.gas>0 and state.brake==0 and not state.recovery)

-- Zandvoort regression: learn from stable ~33% braking without treating
-- the linear response per unit pedal travel as the available tyre force.
local d={steer=0,error=0,gas=0,brake=.33}
local c={v=49,gear=4,actualGas=0,actualBrake=.33,spin=.02,slip=.17,grip=.98,out=0}
local car={braking=10.6}
for i=1,50 do
  S.observe(d,c,.02,car)
  c.v=c.v-7*.02
end
local _,gain=S.forces(car,c.v,c.gear)
assert(gain>16 and gain<21 and car.stopping[4].count>=3)
assert(S.braking(car,c.v,1)>9.5 and S.braking(car,c.v,1)<11.5)
local n=car.stopping[4].count
for _,k in ipairs({'override','lockSlip','actualGas','out','spin'}) do
  local old=c[k]
  c[k]=1
  for i=1,20 do S.observe(d,c,.02,car) end
  c[k]=old
  assert(car.stopping[4].count==n and not d.window)
end
print('Closed path, boundary invariance, width, invalid input, module swap and 33% brake calibration passed')
