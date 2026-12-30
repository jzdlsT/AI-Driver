-- Synthetic transient bench. Exercise the real longitudinal controller at
-- fixed indicated speed (dyno), varying tyre demand and steering phase.
-- This tests command direction and authority, not elapsed time gains.
package.path='./AIDriver/?.lua;'..package.path
local A=require('./axle_budget')
local M=require('./dynamics')
local G=require('./gearbox')
local R=require('./response')
local n,applied,brakes,shifts=0,0,0,0
local function bench(hz,drive,speed,trust)
  local dt=1/hz
  local cfg={drive=drive,wheelbase=2.63,lateral=8.4}
  local t={vehicle=cfg,policy='self',dash={},n=320,p={},length=640,step=2}
  for i=0,t.n-1 do t.p[i]={turn=.001,k=.001,slope=0,ds=2} end
  local d={t=t,axles=A.new(),gas=0,brake=0,steer=0,time=0,error=0,
    slip=.77,beta=.01,stopping=11,thrust=13,overrun=1.5,trustBrake=trust,trustGas=trust,
    brakeSD=.6,driveSD=.7}
  local c={v=speed,gear=3,rpm=5300,limiter=8000,s=.25,grip=1,out=0,spin=0}
  local response=0
  for j=1,hz*6 do
    local x=j*dt
    local wave=math.sin(x*10)
    d.time=x
    c.lat=10+2.6*wave
    d.steer=.11+.045*math.sin(x*10+1.25)
    local g,b=M.step(d,c,dt,80,0)
    assert(g>=0 and g<=1 and b>=0 and b<=1 and g*b==0)
    local a=d.axles
    if (a.feedGas or 0)>.001 then
      assert(a.futureU>d.utilization and a.forecast>0 and a.rebound>0)
      assert(g<=a.requestGas and b==0)
      response=response+1
    end
    d.gas,d.brake=g,b
  end
  if trust==0 then assert(response==0) end
  applied=applied+response
  -- Same axle model for entry, a speed trace consistent with braking.
  local a=A.new()
  d.gas,d.brake=0,.72
  for j=1,hz do
    local v=speed+10-10*j*dt
    d.steer=.03+.06*j*dt
    A.observe(a,j*dt,v*3.6,3,v*130,0,d.brake,11,1.5)
    A.preview(a,d,cfg,v,.76,dt)
    local b=A.trail(a,8,6,10,.76,11)
    assert(b<=8 and b>=6)
    if b<8 then brakes=brakes+1 assert(trust>0 and a.nextRear<a.nextFront) end
    assert(A.trail(a,8,10,9,.76,11)==8)
  end
  n=n+1
end
for _,hz in ipairs({20,30,60,90,144}) do
  for _,drive in ipairs({'FWD','RWD','AWD'}) do
    for _,v in ipairs({19,32,46}) do
      for _,trust in ipairs({0,.25,.55,.85}) do bench(hz,drive,v,trust) end
    end
  end
end
assert(applied>0 and brakes>0)
-- Same speed in two supported gears. Slow changes are more expensive.
for _,delay in ipairs({.07,.15,.28,.45}) do
  for _,difference in ipairs({-1,0,.35,1,2,3}) do
    local model=R.new()
    local d={t={policy='self',dash={model=model},vehicle={thrust=6}},thrust=6,steer=0,preview=80,shiftCost=delay}
    local c={v=36,gear=3,count=6,gas=1,brake=0,spin=0,autoClutch=true,nextKmh=194,limiter=8000,rpm=7200}
    for g=3,4 do model.cells[10000+100*g+6]={w=40,mean=6+(g-3)*difference,m2=0} end
    local dir=G.step(d,c,.02)
    local expected=difference*40/43*(1.4-delay)>6*delay
    assert((dir==1)==expected)
    if dir==1 then shifts=shifts+1 end
  end
end
assert(shifts>0 and shifts<24)
print('PASS 073 synthetic demand sweeps',n,'pickup frames',applied,'release calls',brakes,'paid shifts',shifts,'of 24')
