-- Synthetic straight. Place a speed constraint at a known distance and
-- integrate the controller's actual pedal commands, including ramp time.
local D=require('driver')
local function straight(thrust,top)
  local t={p={},n=1000,step=2,length=2000,
    vehicle={thrust=thrust,braking=10.6,top=top,lock=.279,wheelbase=2.67,launch=.33}}
  for i=0,t.n-1 do t.p[i]={x=i*2,z=0,ds=2,k=0} end
  local c={x=200,z=0,fx=1,fz=0,v=15,s=.1,gear=3,grip=1,slip=0,spin=0,out=0}
  return t,c
end
for _,thrust in ipairs({3.6,6.5,12}) do
  local t,c=straight(thrust,84)
  local d=D.new(t,.92)
  for i=1,100 do D.step(d,c,.02) end
  assert(d.gas==1 and d.target>80 and d.brake==0,'Full throttle unreachable')
  c.spin=.35
  for i=1,30 do D.step(d,c,.02) end
  assert(d.gas<.3 and d.limit=='traction')
  c.v,c.spin=1,0
  for i=1,30 do D.step(d,c,.02) end
  assert(d.gas<=.33)
  c.v=95
  for i=1,30 do D.step(d,c,.02) end
  assert(d.brake>.9 and d.gas==0)
  c.lockSlip=.45
  for i=1,30 do D.step(d,c,.02) end
  assert(d.brake<.25 and d.limit=='lock')
end
do
  local t,c=straight(6.5,90)
  local d=D.new(t,.92)
  local cfg=t.vehicle
  local function sample(a,n)
    for i=1,n do
      c.actualGas,c.actualBrake=d.gas,d.brake
      c.v=c.v+a*.02
      D.step(d,c,.02)
    end
  end
  c.override=true
  sample(0,60)
  assert(not cfg.power)
  c.override=false
  sample(2,40)
  assert(cfg.power[301].count>=3 and d.thrust>2 and d.thrust<2.5)
  c.gear=4
  sample(0,1)
  assert(d.thrust==6.5 and not cfg.power[401])
  c.v=25
  sample(0,1)
  assert(d.thrust==6.5 and not cfg.power[402])
  cfg.top=65
  D.plan(t,.92)
  c.v=88
  sample(0,35)
  sample(-10,30)
  assert(cfg.stopping[8].count>=3 and d.stopping<9 and d.stopping>5)
  c.grip=.75
  local count=cfg.stopping[8].count
  sample(0,50)
  assert(cfg.stopping[8].count==count)
end
for _,initial in ipairs({100,150,210}) do
  local t,c=straight(6.5,90)
  local entry=600
  for i=entry/2,entry/2+40 do t.p[i].k=6.2*.92/20^2 end
  local d=D.new(t,.92)
  c.v=initial/3.6
  c.x=entry-(c.v*c.v-400)/(2*10.6*.88*.92)-c.v*.5
  local peak,onset=0,nil
  for i=1,1200 do
    c.s=c.x/t.length
    D.step(d,c,.01)
    if d.brake>.05 and not onset then onset=entry-c.x end
    peak=math.max(peak,d.brake)
    c.v=c.v+.01*(6.5*d.gas-10.6*d.brake-.18-.00038*c.v*c.v)
    c.x=c.x+.01*c.v
    if c.x>=entry then break end
  end
  print(('MODEL ONLY %d km/h brake onset %.1f m, peak %.2f, entry %.1f km/h'):format(initial,onset or -1,peak,c.v*3.6))
  assert(onset and c.x>=entry and peak>.55 and math.abs(c.v-20)<2)
end

-- Finish uses a separate controlled stop, never a racing brake target.
local previous=0
for _,initial in ipairs({60,120,180}) do
  local t,c=straight(6.5,90)
  local d=D.new(t,.92)
  c.v,d.gas,d.finishing=initial/3.6,1,true
  for i=1,2400 do
    c.s=c.x/t.length
    D.step(d,c,.01)
    assert(d.gas==0 and d.brake>0 and d.limit=='finish')
    c.v=math.max(0,c.v-.01*(10.6*d.brake+.18+.00038*c.v*c.v))
    c.x=c.x+.01*c.v
    if c.v==0 then break end
  end
  local distance=c.x-200
  assert(c.v==0 and distance>previous and distance<(initial/3.6)^2/6)
  previous=distance
  print(('MODEL ONLY Finish %d km/h stopped in %.1f m'):format(initial,distance))
end
