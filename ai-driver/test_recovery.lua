-- Deterministic recovery tests on a synthetic circle. Freeze game progress on purpose.
local D=require('driver')
local ring=D.build(240*math.pi,function(s)
  return 120*math.cos(2*math.pi*s),120*math.sin(2*math.pi*s),5,5,0
end)
local function setup(offset,yaw)
  return D.new(ring,.92), {x=120+offset,z=0,y=.35,fx=-math.sin(yaw),fz=math.cos(yaw),
    gear=1,v=0,s=.3,slip=0,spin=0,out=4,grip=.7}
end
if not compareBarrier then
local count,worst=0,0
for _,hz in ipairs({30,60,144}) do
  for _,offset in ipairs({-42,-20,-10,10,20,42}) do
    for _,angle in ipairs({-135,-90,-45,0,45,90,135,180}) do
      local dt,h=1/hz,math.rad(90+angle)
      local d,c=setup(offset,math.rad(angle))
      for step=1,32*hz do
        c.out=math.abs(math.sqrt(c.x*c.x+c.z*c.z)-120)>5 and 4 or 0
        local old=d.steer
        D.step(d,c,dt)
        assert(d.dirty and d.gas*d.brake==0 and math.abs(old-d.steer)<=dt*2.21)
        if not d.recovery then
          assert(c.out==0 and math.abs(d.error)<1.35)
          worst=math.max(worst,step*dt)
          count=count+1
          break
        end
        c.v=math.max(0,c.v+dt*(3.6*d.gas-9.5*d.brake-.17))
        h=h+c.v*dt*math.tan(.48*d.steer)/2.3
        c.fx,c.fz=math.cos(h),math.sin(h)
        c.x,c.z=c.x+c.fx*c.v*dt,c.z+c.fz*c.v*dt
      end
      assert(not d.recovery,('failed %d Hz offset=%d yaw=%d error=%.2f'):format(hz,offset,angle,d.error))
    end
  end
end
print(('MODEL ONLY %d rejoins, worst %.2f s'):format(count,worst))
for _,rear in ipairs({0,8}) do
  local d,c=setup(12,0)
  c.clearance=function() return 0,rear end
  local requested=false
  for i=1,300 do
    D.step(d,c,1/60)
    requested=requested or d.gearRequest==-1
    assert(d.gas==0)
  end
  assert(requested==(rear>0) and (rear>0 or d.rescue))
end
local d,c=setup(10,0)
c.unstable=true
for i=1,120 do D.step(d,c,1/60) end
assert(d.rescue and d.brake>0 and d.gas==0)
print('Blocked front, blocked rear and unstable chassis guards passed')

-- Ground hits use the second height, but a hidden wall or unknown normal still stops us.
local function slope(upper,ny)
  return D.scan(function(x,z,dx,dz,len,height)
    if dx~=1 then return -1 end
    if height>0 then return upper,0 end
    return 2.1,ny
  end)
end
local front,rear,left,right,ground=slope(-1,.97)
assert(front>3 and front<4 and ground==3 and rear==10 and left==7 and right==7)
assert(slope(2.4,.97)<.5 and slope(-1,nil)<.2 and slope(-1,.6)<.2)
for _,blocked in ipairs({-1,1}) do
  local d,c=setup(12,0)
  c.clearance=function() return 0,8,blocked==-1 and 1 or 6,blocked==1 and 1 or 6,0 end
  for i=1,100 do D.step(d,c,1/60) end
  assert(d.gearRequest==-1 and d.recovery.turn==-blocked)
  c.gear=-1
  for i=1,30 do D.step(d,c,1/60) end
  assert(d.gas>0 and d.steer*blocked>0)
  c.clearance=function() return 0,.4,3,3,0 end
  c.v,c.forward=1,-1
  for i=1,10 do D.step(d,c,1/60) end
  assert(d.target==0 and d.brake>0 and d.gas==0)
  c.clearance=function() return 0,8,3,3,0 end
  D.step(d,c,1/60)
  assert(d.target==0,'braking must latch until stationary')
end
print('Ground, hidden wall, turn choice and sudden rear obstruction passed')

-- Reproduce the trend of the 8.90 m and 21.07 m incidents. An adverse
-- reverse is cut short, then a different exit is required on the next try.
for _,offset in ipairs({8.90,21.07}) do
  local d,c=setup(offset,0)
  c.clearance=function() return 0,9,6,4,0 end
  for i=1,100 do D.step(d,c,1/60) end
  c.gear,c.v,c.forward=-1,1,-1
  for i=1,120 do
    c.x=c.x+1/60
    D.step(d,c,1/60)
    if d.recovery.braking then break end
  end
  assert(d.target==0 and d.recovery.braking and d.recovery.reverse<1.8)
  c.v,c.forward=0,0
  D.step(d,c,1/60)
  c.gear=0
  D.step(d,c,1/60)
  assert(d.gearRequest==1 and d.gas==0)
  c.gear=1
  for i=1,100 do D.step(d,c,1/60) end
  assert(d.recovery.attempts==1 and d.recovery.turn==1 and d.gearRequest==-1)
end
print('Worsening offset, neutral interlock and changed exit passed')
end

-- Start nose-first at a barrier. Use the same local rays as the CSP adapter,
-- a signed bicycle model and a rectangular body to detect contact independently.
local function barrier(hz,side,angle,mu,delay,grade)
  local dt,h=1/hz,math.rad(angle)+(side<0 and math.pi or 0)
  local d,c=setup(12*side,h-math.pi/2)
  local wall=c.x+side*2.25
  local speed,backed,minimum,pending=0,0,10,0
  c.grip=mu
  c.clearance=function()
    return D.scan(function(x,z,dx,dz,length,height)
      local origin=c.x+x*c.fx-z*c.fz
      local dir=dx*c.fx-dz*c.fz
      -- Optional rising strip between wall and track. The sensor stays
      -- horizontal at a fixed ride height. No suspension or gravity model.
      if grade and dir*side<0 then
        local base=math.max(0,5-side*(c.x-120))*grade
        local y=base+.52+(height or 0)
        local hit=(5-side*(origin-120)-y/grade)/(side*dir)
        if y<=3*grade and hit>=0 and hit<=length then
          return hit,1/math.sqrt(1+grade^2)
        end
      end
      if dir*side<=0 then return -1 end
      local hit=(wall-origin)/dir
      return hit<=length and hit or -1,0
    end)
  end
  for k=1,34*hz do
    c.out=math.abs(math.sqrt(c.x*c.x+c.z*c.z)-120)>5 and 4 or 0
    c.v,c.forward=math.abs(speed),speed
    D.step(d,c,dt)
    assert(d.dirty and not d.rescue and d.gas*d.brake==0,
      ('stranded hz=%d side=%d angle=%d err=%.2f'):format(hz,side,angle,d.error))
    if not d.recovery then
      assert(backed>1 and c.out==0 and c.gear==1 and minimum>0)
      return k*dt,minimum
    end
    -- The app also requests first automatically in neutral between shifts.
    local request=d.gearRequest
    if request==0 and c.gear==0 then request=1 end
    if request~=0 then
      if d.gearRequest~=0 then assert(c.v<.3 and d.gas==0) end
      pending=pending+dt
      if pending>=delay then c.gear=request
      elseif pending>=delay/2 then c.gear=0 end
    else pending=0 end
    speed=speed+dt*3.6*d.gas*c.gear*mu
    speed=(speed<0 and -1 or 1)*math.max(0,math.abs(speed)-dt*(9.5*d.brake*mu+.17))
    backed=backed+math.max(0,-speed)*dt
    h=h+speed*dt*math.tan(.48*d.steer)/2.3
    c.fx,c.fz=math.cos(h),math.sin(h)
    c.x,c.z=c.x+c.fx*speed*dt,c.z+c.fz*speed*dt
    local gap=side*(wall-c.x)-1.85*math.abs(c.fx)-.82*math.abs(c.fz)
    minimum=math.min(minimum,gap)
    assert(gap>0,('contact hz=%d side=%d angle=%d t=%.2f gap=%.3f'):format(hz,side,angle,k*dt,gap))
  end
  error('timeout')
end
if compareBarrier then return barrier end
local function sweep(mu,delay,angles)
  local slowest,closest,n=0,10,0
  for _,hz in ipairs({30,60,144}) do
    for _,side in ipairs({1,-1}) do
      for _,angle in ipairs(angles) do
        local t,gap=barrier(hz,side,angle,mu,delay)
        slowest,closest,n=math.max(slowest,t),math.min(closest,gap),n+1
      end
    end
  end
  print(('MODEL ONLY %d barrier rejoins, force scale %.2f delay %.2f s, worst %.2f s, closest %.3f m'):
    format(n,mu,delay,slowest,closest))
end
sweep(1,0,{0,-20,20})
sweep(.8,.95,{0,-10,10,-25,25,-40,40})
sweep(.6,.95,{0,-10,10,-25,25,-40,40})
