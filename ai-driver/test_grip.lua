-- Independent simulated brake events with signed speed checks and missing data.
package.path='./AIDriver/?.lua;'..package.path
local G=require('./grip')
local O=require('./observer')
local sink=assert(io.open(destination,'w'))
ac={log=function(msg) sink:write('mock ',msg,'\n') end}
local car={timestamp=10000000,gear=4,gas=0,brake=0,steer=0,rpm=6000,speedMs=47.6,
  acceleration={x=0,z=0},localAngularVelocity={y=0},wheels={},wheelsOutside=0,compoundIndex=1,
  tractionControlInAction=false,absInAction=false,tractionControlMode=3,absMode=2,isLapValid=true,
  lapCount=1,splinePosition=.01}
for i=0,3 do
  car.wheels[i]={tyreLoadedRadius=.31,angularSpeed=47.6/.31,slipRatio=0,slipAngle=0,ndSlip=.7,
    load=3000,surfaceGrip=1,tyreCoreTemperature=81,tyrePressure=26,suspensionTravel=.02}
end
local sim={roadGrip=1}
local d={brakeOverride=0,throttleOverride=0,limit='braking',target=43,feedback=-3,feedforward=-4}
local cmd={gas=0,brake=0,steer=0}
local o=O.new({carID='model',layout='ks_zandvoort',vehicle={drive='RWD'}},'M')
o.interval=0 -- exercise all rejection cases even for adjacent frames
local function step(dt)
  car.timestamp=car.timestamp+dt*1000
  for i=0,3 do
    local w=car.wheels[i]
    w.angularSpeed=car.speedMs*(1+(w.delta or 0))/.31
  end
  O.sample(o,d,car,sim,cmd,dt)
end
local function event(decel,extra)
  car.speedMs,car.acceleration.z,car.brake,cmd.brake=47.6,0,0,0
  for i=1,35 do step(.02) end
  car.brake,cmd.brake,car.acceleration.z=.52,.52,-decel/9.80665
  for i=1,33 do
    car.speedMs=car.speedMs-decel*.02
    step(.02)
    if i==10 then assert((o.label:find('km/h')~=nil)==extra,o.label) end
  end
end
event(7,false)
event(7.2,false)
event(7.4,true)
car.compoundIndex=2
event(7.1,false)
car.compoundIndex=1
car.absInAction=true
step(.02)
assert(o.label:find('ABS'))
car.absInAction=false
car.tractionControlInAction=true
step(.02)
assert(o.label:find('TC'))
car.tractionControlInAction=false
step(.12)
assert(o.label:find('gap'))
step(0)
assert(o.label:find('gap'))
car.wheels[0].load=0
step(.02)
assert(o.label:find('unloaded'))
car.wheels[0].load=3000
car.wheels[0].tyreLoadedRadius=nil
step(.02)
assert(o.label:find('missing'))
car.wheels[0].tyreLoadedRadius=.31
car.brake,cmd.brake,car.gas,cmd.gas=0,0,.8,.8
for i=1,20 do step(.02) end
car.wheels[3].delta,car.wheels[3].slipRatio=.22,-.2
step(.02)
assert(o.label:find('spin%-risk'))
o.drive='FWD'
step(.02)
assert(not o.label:find('spin%-risk'))
car.wheels[3].delta,car.wheels[3].slipRatio=-.24,.25
car.brake,cmd.brake,car.gas,cmd.gas=.6,.6,0,0
step(.02)
assert(o.label:find('lock%-risk'))
d.shift=true
step(.02)
assert(o.label:find('shift'))
d.shift=nil
d.throttleOverride=.01
step(.02)
assert(o.label:find('override'))
d.throttleOverride=0
car.speedMs=2
step(.02)
assert(o.label:find('speed'))
local n=o.count
car.splinePosition=.6
step(.02)
assert(o.count==n+1,'raw mode must cover the entire circuit')
O.close(o,'test')
sink:close()
print('AD40 calibration, held-out predictions, axle signs and rejection gates passed')
