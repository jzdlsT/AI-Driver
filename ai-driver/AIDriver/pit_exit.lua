-- Open pit route. No game calls, never follow the lap spline through a pit wall.
local P={}
local min,max,sqrt=math.min,math.max,math.sqrt
local function clamp(x,l,h) return min(h,max(l,x)) end
-- AC v7 point records. CSP LuaJIT does not require string.unpack or FFI.
local function uint(data,i)
  local a,b,c,d=data:byte(i,i+3)
  return a+256*(b+256*(c+256*d))
end
local function float(data,i)
  local u=uint(data,i)
  local e=math.floor(u/8388608)%256
  if e==0 then return 0 end
  assert(e<148,'Pit coordinates invalid')
  return (u<2147483648 and 1 or -1)*(1+u%8388608/8388608)*2^(e-127)
end
function P.decode(data)
  assert(data and #data>=16 and uint(data,1)==7,'Pit route unavailable')
  local n=uint(data,5)
  assert(n>=10 and n<=24000 and #data>=16+n*20,'Pit route truncated')
  local t={}
  for i=17,16+n*20,20 do
    local p={x=float(data,i),y=float(data,i+4),z=float(data,i+8)}
    local a=t[#t]
    local ds=a and sqrt((p.x-a.x)^2+(p.z-a.z)^2) or 0
    assert(ds<=20,'Pit route discontinuity')
    if not a or ds>.05 then
      p.s=a and a.s+ds or 0
      t[#t+1]=p
    end
  end
  assert(#t>=10 and t[#t].s>30,'Pit route too short')
  return t
end
local function locate(t,c,idx)
  local best,k=math.huge,nil
  for i=idx and max(1,idx-5) or 1,idx and min(#t-1,idx+20) or #t-1 do
    local p=t[i]
    local dist=(p.x-c.x)^2+(p.z-c.z)^2+((c.y or p.y)-p.y)^2
    if dist<best then best,k=dist,i end
  end
  local a,b=t[k],t[k+1]
  return k,sqrt(best),((b.x-a.x)*c.fx+(b.z-a.z)*c.fz)/(b.s-a.s)
end
function P.begin(t,c)
  local i,e,dir=locate(t,c)
  if e>10 or dir<.35 or t[#t].s-t[i].s<15 then return nil end
  return {route=t,i=i,stuck=0}
end
function P.joinable(t,c,ref)
  if c.out~=0 then return false end
  local refDist=(ref.x-c.x)^2+(ref.z-c.z)^2
  local origin=math.floor(c.s*t.n)
  for k=origin-8,origin+8 do
    local a,b=t.p[k%t.n],t.p[(k+1)%t.n]
    local dx,dz=b.x-a.x,b.z-a.z
    local x,z=c.x-a.x,c.z-a.z
    if (not a.y or not c.y or math.abs(a.y-c.y)<3)
      and (dx*c.fx+dz*c.fz)>.88*a.ds then
      if refDist<6.25 and x*x+z*z<16 then return true end
      -- On wide bends the legal racing line and raw spline can be
      -- several metres apart. Require a local forward projection and
      -- verified centre clearance, still outside the pit and on track.
      if a.freeLo and a.freeHi and a.offset and a.ds>0 then
        local along=(dx*x+dz*z)/a.ds
        local side=(dx*z-dz*x)/a.ds
        if math.abs(along)<=a.ds*.6 and side>=a.freeLo and side<=a.freeHi
          and math.abs(side)<1 and refDist<(math.abs(a.offset)+2.5)^2
          then return true end
      end
    end
  end
  return false
end
function P.step(d,c,dt,cfg)
  local p=d.pit
  local t=p.route
  local i,e,dir=locate(t,c,p.i)
  local a=t[i]
  p.i=i
  p.stuck=c.v<.25 and p.stuck+dt or 0
  local j=i+1
  while j<#t and t[j].s-a.s<6+.5*c.v do j=j+1 end
  local dx,dz=t[j].x-c.x,t[j].z-c.z
  local side=dz*c.fx-dx*c.fz
  local angle=math.atan(2*cfg.wheelbase*side/max(1,dx*dx+dz*dz))/cfg.lock
  local target=min(c.box and 3 or 7,(c.limitKmh or 40)/3.6*.85,7/(1+math.abs(angle)))
  if cfg.adaptiveLaunch then
    -- Follow the session limit with a delay margin; slow for the stall,
    -- a tight turn, or a short remaining length of visible route.
    local k=math.abs(math.tan(angle*cfg.lock))/cfg.wheelbase
    target=min((c.limitKmh or 40)/3.6-.55,sqrt(3.2/max(.001,k)),
      sqrt(max(0,8*(t[#t].s-a.s-10))))
    if c.box then target=min(target,3.5) end
  end
  if c.clearance then
    local front=c.clearance()
    target=min(target,sqrt(max(0,(cfg.adaptiveLaunch and 10 or 6)*(front-1.3))))
  end
  if e>10 or dir<.15 or c.unstable or c.gear<0 or dt>.3 or p.stuck>7
    or t[#t].s-a.s<10 or (c.forward and c.forward<-.5) then p.hold=true end
  d.steer=d.steer+clamp(clamp(angle,-.85,.85)-d.steer,-2*dt,2*dt)
  d.target,d.limit,d.error,d.time=p.hold and 0 or target,'pit',e,d.time+dt
  if cfg.adaptiveLaunch then
    local gap=d.target-c.v
    local demand=clamp((gap*1.1+.2)/(cfg.thrust or 5),0,1)
    local slip=math.max(0,(c.launchSpin or 0)-.10)*clamp((c.v-.35)/2,0,1)
    demand=demand/(1+6*slip)
    local stop=p.hold or d.target<.1
    d.brake=stop and .65 or clamp(-gap*.28,0,1)
    d.gas=d.brake>0 and 0 or d.gas+clamp(demand-d.gas,-3.6*dt,1.35*dt)
  else
    d.gas=clamp((d.target-c.v)*.19,0,.30)
    d.brake=p.hold and .65 or clamp((c.v-d.target)*.27,0,.65)
  end
  if c.gear==0 then d.gas=0 end
  if not p.hold and not c.inPit and e<2 and dir>.87 and c.onRoute then
    p.clear=(p.clear or 0)+dt
    return p.clear>.35
  end
  p.clear=0
  return false
end
return P
