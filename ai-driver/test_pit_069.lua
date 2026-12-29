package.path='./AIDriver/?.lua;'..package.path
local P=require('./pit_exit')
local cfg={wheelbase=2.65,lock=.49,adaptiveLaunch=true,halfLength=2.5,halfWidth=1}
local route={}
for i=0,450 do route[i+1]={x=i,y=0,z=0,s=i} end
local function start(limit,wall,ground)
  local c={x=0,z=0,fx=1,fz=0,v=0,gear=1,limitKmh=limit,inPit=true}
  local d={pit=assert(P.begin(route,c)),steer=0,gas=0,time=0}
  local function ray(x,z,dx,dz,len)
    assert(math.abs(dx*dx+dz*dz-1)<.0001)
    if wall and x+c.x<=wall and x+c.x+dx*len>=wall and z>0 then
      return (wall-x-c.x)/dx,ground and 1 or 0
    end
    return -1
  end
  c.clearance=function(p,car,range) return P.scan(ray,cfg,p,car,range) end
  return d,c
end
for _,limit in ipairs({40,60,80}) do
  local d,c=start(limit)
  c.box=true
  P.step(d,c,.02,cfg)
  assert(d.target==3.5 and d.pit.reason=='box')
  c.box=false
  P.step(d,c,.02,cfg)
  assert(d.pit.scan=='clear' and math.abs(d.target*3.6-limit+1.98)<.01)
  print(('clear pit %d -> %.2f km/h'):format(limit,d.target*3.6))
  for _,ground in ipairs({true,false}) do
    for _,hz in ipairs({30,144}) do
      local state,car=start(limit,95,ground)
      car.v=limit/3.6-.55
      local seen=false
      for j=1,hz*24 do
        P.step(state,car,1/hz,cfg)
        if state.pit.scan==(ground and 'unknown' or 'hit') then seen=true end
        car.v=math.max(0,car.v+(6*state.gas-8*state.brake-.1)/hz)
        car.x=car.x+car.v/hz
        assert(car.x+cfg.halfLength<95,'wall contact at '..limit..' km/h')
        if car.v==0 then break end
      end
      assert(seen and car.v==0 and car.x>75)
    end
  end
end
local d,c=start(60)
c.clearance=function(p,car,len) return P.scan(function() return nil end,cfg,p,car,len) end
P.step(d,c,.02,cfg)
assert(d.target==0 and d.brake>0 and d.gas==0)
local twisted={}
for i=0,80 do twisted[i+1]={s=i,x=100*math.sin(i/100),z=100*(1-math.cos(i/100))} end
local h,kind=P.scan(function(x,z,dx,dz,len)
  if x>15 and dz>.15 then return 3,0 end
  return -1
end,cfg,{route=twisted,i=1},c,34)
assert(kind=='hit' and h>15 and h<20)
print('PASS pit scan, bends, box, crest, no signal, braking and limits')
