-- Synthetic 90-degree turn. All alternatives share position and heading
-- at each gate. Vary the shape of one cubic Bezier inside the same bend.
local M=dofile('experiments/line_envelope.lua')
local function line(a,b,mu,n)
  local path={}
  local function add(ds,k,surface)
    path[#path+1]={ds=ds,k=k,surface=surface,legal=true}
  end
  for i=1,150 do add(1,0,1) end
  local r=55
  n=n or 120
  for i=1,n do
    local t=(i-.5)/n
    local u=1-t
    local x=3*(u*u*a+2*u*t*(r-a))
    local y=3*(2*u*t*(r-b)+t*t*b)
    local dx=6*(-u*a+(u-t)*(r-a))
    local dy=6*((u-t)*(r-b)+t*b)
    local ds=math.sqrt(x*x+y*y)
    -- One fixed patch in world space, identical for all candidates.
    local px=-r*u^3+3*(a-r)*u*u*t
    local py=3*u*t*t*(r-b)+r*t^3
    local outer=(px+r)^2+(py-r)^2>57^2
    add(ds/n,(x*dy-y*dx)/ds^3,outer and mu or 1)
  end
  for i=1,270 do add(1,0,1) end
  return path
end
local function vehicle(power,aero)
  return {power=power,aero=aero,lateral=10,drive=10,brake=13}
end
local function best(car,mu,n)
  local time,id=math.huge
  for a=23,38,3 do
    for b=23,38,3 do
      local path=line(a,b,mu,n)
      local t,v=M.time(car,path,42,32)
      assert(t,v)
      assert(v[1]==42 and v[#v]==32)
      for j,p in ipairs(path) do
        local acc,dec,use=M.room(car,p,math.max(v[j],v[j+1]))
        local ax=(v[j+1]^2-v[j]^2)/(2*p.ds)
        assert(use<=1.00001 and ax<=acc+.0001 and -ax<=dec+.0001)
      end
      if t<time then time,id=t,a..'/'..b end
    end
  end
  print(car.power,car.aero,mu,n,id,time)
  return id
end
for _,n in ipairs({120,240}) do
  local low=best(vehicle(60,0),1,n)
  local base=best(vehicle(200,0),1,n)
  local aero=best(vehicle(200,.008),1,n)
  local patch=best(vehicle(200,0),.7,n)
  assert(low~=base and aero~=base and patch~=base)
end
local car=vehicle(200,0)
local p=line(32,32,1)
local function rejects(why,...)
  local t,reason=M.time(car,p,...)
  assert(not t and reason==why)
end
rejects('entry',110,32)
rejects('exit',42,110)
p[200].surface=nil
rejects('unknown-surface',42,32)
p[200].legal=false
rejects('boundary',42,32)
print('PASS 051: power, speed-dependent support, surface and matched gates')
