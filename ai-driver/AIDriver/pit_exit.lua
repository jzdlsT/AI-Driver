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
-- Local coordinates are horizontal, y is positive up. Sample the road
-- vertically, then cast between points above it. Never promote a floor
-- collision to a miss: a crest can hide a wall. Reuse endpoints only
-- within this scan, separately for each of the three vehicle lanes.
function P.terrainRay(cast)
  local last={}
  local function ground(x,z,y,depth)
    local hit,ny=cast(x,y,z,0,-1,0,depth)
    if not hit or hit~=hit or hit<0 or hit>depth then return nil,'no-floor' end
    if not ny or not (ny>=.92) then return nil,'slope' end
    return y-hit
  end
  return function(x,z,dx,dz,len,_,lane)
    local a=last[lane]
    local y,reason
    if a and math.abs(a.x-x)<.001 and math.abs(a.z-z)<.001 then
      y=a.y
    else
      y,reason=ground(x,z,.8,2.4)
      if not y then return nil,nil,reason end
    end
    local nx,nz=x+dx*len,z+dz*len
    local rise=.2*len+.15
    local h,why=ground(nx,nz,y+rise,2*rise)
    if not h then return nil,nil,why end
    local dy=h-y
    if math.abs(dy)>.2*len+.04 then return nil,nil,'grade' end
    if not a then a={} last[lane]=a end
    a.x,a.z,a.y=nx,nz,h
    local distance=sqrt(len*len+dy*dy)
    local ratio=len/distance
    local hit,ny=cast(x,y+.30,z,dx*ratio,dy/distance,dz*ratio,distance)
    if not hit or hit~=hit or hit>distance or hit<0 and hit~=-1 then return nil,nil,'signal' end
    if hit<0 then return -1 end
    return hit*ratio,ny
  end
end

-- Trace a short straight from the body, then follow the pit spline. Each
-- chord starts at the previous endpoint. A miss verifies only that chord.
-- This adapter reports static geometry, never the whereabouts of other cars.
function P.scan(ray,cfg,p,c,range)
  local t,i=p.route,p.i
  local half,width=cfg.halfLength or 1.95,cfg.halfWidth or .8
  local x,z,dist=0,0,0
  local origin=t[i].s
  local function segment(nx,nz)
    local a,b=nx-x,nz-z
    local len=sqrt(a*a+b*b)
    if len<.01 then return max(0,dist-half),'unknown','short' end
    local bound,why=len,nil
    for lane=-1,1 do
      local hit,ny,cause=ray(x,z+lane*width,a/len,b/len,len,0,lane)
      if not hit or hit~=hit or hit>len or hit<0 and hit~=-1 then
        return max(0,dist-half),'unknown',cause or 'signal'
      end
      if hit>=0 and hit<=bound then
        bound,why=hit,ny and ny>=.92 and 'unknown' or 'hit'
      end
    end
    if why then return max(0,dist+bound-half),why,why=='hit' and 'obstacle' or 'crest' end
    x,z,dist=nx,nz,dist+len
  end
  local front,why,cause=segment(half+5,0)
  if front then return front,why,cause end
  local goal=half+range
  local along=half+5
  while along<goal do
    along=min(goal,along+10)
    local at=origin+along
    while i<#t and t[i+1].s<at do i=i+1 end
    if i>=#t then return dist-half,'end' end
    local a,b=t[i],t[i+1]
    local u=(at-a.s)/(b.s-a.s)
    local dx,dz=a.x+(b.x-a.x)*u-c.x,a.z+(b.z-a.z)*u-c.z
    local nx,nz=dx*c.fx+dz*c.fz,dz*c.fx-dx*c.fz
    if nx<=x then return dist-half,'unknown','heading' end
    front,why,cause=segment(nx,nz)
    if front then return front,why,cause end
  end
  return dist-half,'clear'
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
    target=max(0,(c.limitKmh or 40)/3.6-.55)
    p.reason='limit'
    local curve=sqrt(3.2/max(.001,k))
    local ending=sqrt(max(0,8*(t[#t].s-a.s-10)))
    if curve<target then target,p.reason=curve,'turn' end
    if ending<target then target,p.reason=ending,'end' end
    if c.box and target>3.5 then target,p.reason=3.5,'box' end
    if c.clearance then
      -- 4 m/s^2 plus 0.35 s for pedal response. Include current speed
      -- even if the next curve already asks for a lower speed.
      local v=max(target,c.v)
      p.front,p.scan,p.cause=c.clearance(p,c,max(12,3+.35*v+v*v/8))
      local visible=sqrt(1.4^2+8*max(0,(p.front or 0)-1.3))-1.4
      if visible<target then target,p.reason=visible,p.scan or 'visible' end
    end
  elseif c.clearance then
    target=min(target,sqrt(max(0,6*(c.clearance()-1.3))))
  end
  if e>10 or dir<.15 or c.unstable or c.gear<0 or dt>.3 or p.stuck>7
    or t[#t].s-a.s<10 or (c.forward and c.forward<-.5) then p.hold=true end
  if p.hold then p.reason="hold" end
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
-- Read-only engineering check for other layouts. Same v7 reader as the pit route.
-- The active vehicle still uses CSP's live spline.
function P.checkMain(data)
  if not data or #data<20 or uint(data,1)~=7 then return '格式' end
  local n=uint(data,5)
  if n<50 or 20+92*n>#data or uint(data,17+20*n)~=n then return '缺段' end
  local length,ox,oz,px,pz=0
  for i=0,n-1 do
    local j=17+20*i
    local x,z=float(data,j),float(data,j+8)
    local k=41+20*n+72*i
    local a,b=float(data,k),float(data,k+4)
    if a<=0 or b<=0 or a>=100 or b>=100 then return '宽度' end
    if px then length=length+sqrt((x-px)^2+(z-pz)^2) else ox,oz=x,z end
    px,pz=x,z
  end
  length=length+sqrt((ox-px)^2+(oz-pz)^2)
  if length<=400 or length>=30000 then return '长度' end
  return '通过'
end
return P
