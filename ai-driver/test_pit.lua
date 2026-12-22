package.path='./AIDriver/?.lua;'..package.path
local P=require('./pit_exit')
local G=require('./gearbox')
local function binary(f)
  local h=assert(io.open(folder..'/ai/'..f..'.ai','rb'))
  local data=h:read('*a')
  h:close()
  return data
end
local raw=binary('pit_lane')
local route=P.decode(raw)
assert(not pcall(P.decode,raw:sub(1,80)))
assert(not pcall(P.decode,''))
local track=require('./driver').build(length,function(s)
  return table.unpack(points[math.floor(s*#points+.5)%#points+1])
end,{halfWidth=1,edgeReserve=.45,lateral=6.6,braking=10.6})
local function nearLine(c)
  local best,k=math.huge,nil
  for j,b in ipairs(points) do
    local r=(c.x-b[1])^2+(c.z-b[2])^2
    if r<best then best,k=r,j end
  end
  c.s,c.out=(k-1)/#points,0
  return P.joinable(track,c,{x=points[k][1],z=points[k][2]})
end
local i=math.floor(#route*.45)
local a,b=route[i],route[i+1]
local h=math.atan(b.z-a.z,b.x-a.x)
local cfg={wheelbase=2.65,lock=.49,adaptiveLaunch=adaptive}
local fastest=0
for _,hz in ipairs({30,60,144}) do
  for _,offset in ipairs({-4,0,4}) do
    local yaw=h
    local c={x=a.x-offset*math.sin(h),z=a.z+offset*math.cos(h),fx=math.cos(h),fz=math.sin(h),gear=1,v=0,limitKmh=60}
    local d={pit=assert(P.begin(route,c)),steer=0,time=0,gas=0}
    local merged=false
    for k=1,120*hz do
      c.box=d.pit.i<i+5
      c.inPit=d.pit.i<#route*.65
      if c.inPit then c.onRoute=false elseif k%3==0 then c.onRoute=nearLine(c) end
      merged=P.step(d,c,1/hz,cfg)
      fastest=math.max(fastest,c.v)
      assert(not d.pit.hold and d.gas*d.brake==0 and c.v<(adaptive and c.limitKmh/3.6 or 8))
      if merged then break end
      c.v=math.max(0,c.v+(6*d.gas-9*d.brake-.15)/hz)
      yaw=yaw+c.v*math.tan(d.steer*cfg.lock)/cfg.wheelbase/hz
      c.fx,c.fz=math.cos(yaw),math.sin(yaw)
      c.x,c.z=c.x+c.fx*c.v/hz,c.z+c.fz*c.v/hz
    end
    assert(merged and not c.inPit and nearLine(c))
  end
end
if adaptive then assert(fastest>8) print('S max km/h',fastest*3.6) end
local c={x=a.x,z=a.z,fx=-math.cos(h),fz=-math.sin(h),gear=1,v=0}
assert(not P.begin(route,c))
c.fx,c.fz=-c.fx,-c.fz
local d={pit=assert(P.begin(route,c)),steer=0,time=0,gas=0}
c.clearance=function() return .3 end
for k=1,400 do P.step(d,c,.02,cfg) assert(d.gas==0) end
assert(d.pit.hold and d.brake>.5)
print('MODEL ONLY 9 pit departures and guarded stop passed',folder)
if adaptive then
  local state={}
  local obs={adaptiveLaunch=true,gear=1,rpm=2400,v=.2,brake=0,override=true}
  local _,u
  for i=1,15 do _,u=G.step(state,obs,.02) end
  local high=u
  obs.rpm=420
  _,u=G.step(state,obs,.02)
  assert(high>.45 and u<.1)
  obs.rpm=2000
  local _,nextU=G.step(state,obs,.02)
  assert(nextU>u and nextU<=u+.041)
end
local s={}
local v={gear=3,count=6,v=40,limiter=8000,rpm=7800,gas=1,brake=0,spin=0,lowerKmh=126}
assert(G.step(s,v,.02)==1)
for n=1,10 do assert(G.step(s,v,.02)==0) end
v.gear=4
assert(G.step(s,v,.02)==0 and not s.shift)
v.brake,v.gas,v.rpm=.9,0,5000
for n=1,20 do assert(G.step(s,v,.02)==0) end
v.v=25
assert(G.step(s,v,.02)==-1)
v.gear=3
assert(G.step(s,v,.02)==0 and not s.shift)
v.auto=true
assert(G.step({},v,.02)==0)
v.auto=false
local refused,issued={},0
for k=1,300 do if G.step(refused,v,.02)~=0 then issued=issued+1 end end
assert(issued>3 and issued<=6 and refused.shiftFault)
for k=1,300 do G.step(refused,v,.02) end
assert(refused.shiftAbort and refused.missed==6)
print('Shift acknowledgement, over-rev guard, auto mode and refused shifts passed')
