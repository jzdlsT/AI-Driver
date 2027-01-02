-- Deterministic component integration. A scripted test stand, not lap times.
package.path='./AIDriver/?.lua;'..package.path
local R=require('./response')
local D=require('./dynamics')
local A=require('./axle_budget')
local S=require('./shadow')
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function run(cfg,hz,observe)
  local m,a=R.new(),A.new()
  local s=observe and S.new()
  local dt=1/hz
  local v,gas,brake,force,checks,preview=25,0,0,0,0,0
  local d={gas=0,brake=0}
  for i=0,100*hz do
    local time=i/hz
    local bend=abs(math.sin(time*.62))^4
    local gear=min(6,1+math.floor(v/12))
    local rpm=2800+3600*(v%12)/12
    local engine=D.engine({gear=gear,v=v,rpm=rpm,limiter=7500})
    local k=math.floor(3.6*v+.5)
    local steer=.12*bend
    local g,b,c,tg,tb,_,sg,sb=R.predict(m,k,gear,steer,5,10)
    local u=.83*bend
    if i==50*hz then
      R.cut(m) A.clear(a)
      if s then S.cut(s) end
    end
    A.observe(a,time,k,gear,rpm,gas,brake,b,c)
    d.steer,d.gas,d.brake=steer,gas,brake
    d.thrust,d.stopping,d.overrun=g,b,c
    d.trustGas,d.trustBrake,d.driveSD,d.brakeSD=tg,tb,sg,sb
    A.preview(a,d,cfg,k/3.6,u,dt)
    if a.predictedSpeed then
      preview=preview+1
      assert(a.predictedSpeed>=0 and a.predictedSpeed<120 and a.nextDrive>=0)
    end
    -- A repeated acceleration, lift and pressure sweep. The two test arms
    -- differ only in diagnostics. Plant constants remain private to this rig.
    local phase=time%10
    local request=phase<5 and 1 or phase<6 and 0 or phase<8.5 and -.7 or .26
    if k<63 then request=.9 elseif k>205 then request=-.8 end
    local neutral=sqrt(1-u*u)
    local drive,stop=A.split(a,cfg,u,neutral,neutral)
    gas,brake=A.pickup(a,max(0,request)*drive,gas,u,dt),max(0,-request)*stop
    assert(gas>=0 and gas<=1 and brake>=0 and brake<=1 and gas*brake==0)
    if s then S.frame(s,1000*time,k,gas,brake,steer,nil,m,gear,5,10) end
    R.push(m,time,k,gear,gas,brake,steer,5,10)
    local traction=cfg.grip*9.81+cfg.aero*v*v
    local road=phase>6 and phase<6.7 and .78 or 1
    local maxForce=road*traction*neutral
    local torque=gas*cfg.power/(1+.00029*v*v)-brake*cfg.stop
    force=force+min(1,dt/cfg.delay)*(max(-maxForce,min(maxForce,torque))-force)
    v=v+dt*(force-.18-.00038*v*v-(1-gas)*engine-.45*math.sin(time*.4))
    assert(v>5 and v<100)
    checks=checks+v*gas-brake
  end
  assert(preview>hz and m.n>10)
  if s then
    assert(not s.failed and not s.disabled and s.residual.n==s.all.paired and s.all.paired>850)
    for _,a in ipairs({s.power,s.brake,s.turn}) do assert(a.paired>50) end
    local t=s.all
    print(('MODEL %s %d Hz n=%d MAE live %.3f linear %.3f net %.3f'):format(
      cfg.drive,hz,t.paired,t.sum[5]/t.paired,t.sum[6]/t.paired,t.sum[7]/t.paired))
  end
  return R.encode(m),checks,v
end
for _,cfg in ipairs({
  {drive='FWD',wheelbase=2.34,grip=.8,power=4,stop=8,aero=0,delay=.18},
  {drive='RWD',wheelbase=2.68,grip=1.2,power=10,stop=14,aero=.002,delay=.09},
  {drive='AWD',wheelbase=2.71,grip=1,power=7,stop=10,aero=.0006,delay=.13}
}) do
  for _,hz in ipairs({20,60,144}) do
    local p,x,v=run(cfg,hz,false)
    local q,y,w=run(cfg,hz,true)
    assert(p==q and x==y and v==w,'observer changed the plant')
  end
end
print('PASS nine paired synthetic rigs, axle forecasts, combined load, response learning and observer isolation')
