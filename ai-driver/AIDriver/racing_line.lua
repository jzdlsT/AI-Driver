-- Closed-circuit planner. Coordinates and clearances are metres. No game API.
-- A cross-section is [reference - left * normal, reference + right * normal].
local R={}
local Capability=require('./capability')
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
local function clamp(v,a,b) return min(b,max(a,v)) end

local function corridor(raw,n,car)
  local half=car.halfWidth or 1
  -- Planning margin, never a verdict about a lap. The adapter supplies
  -- the session policy. Account for body sweep through tighter turns.
  local reserve=car.edgeReserve or .95
  local gates={}
  for i=0,n-1 do
    local p,a,b=raw[i],raw[(i-1)%n],raw[(i+1)%n]
    assert(p.l>0 and p.r>0 and p.l<100 and p.r<100,'Missing or invalid track edges')
    local u,v=raw[(i-4)%n],raw[(i+4)%n]
    local chord=sqrt((v.x-u.x)^2+(v.z-u.z)^2)
    local bend=abs((p.x-u.x)*(v.z-p.z)-(p.z-u.z)*(v.x-p.x))
    local k=8*bend/max(.01,chord^3)
    local sweep=.5*(car.halfLength or 2.3)^2*k
    local pad=reserve
    if car.envelope then
      -- Unknown limits never imply extra paved width. Use the supplied
      -- corridor, leave more room in sharp bends and under uncertainty.
      local uncertainty=.26/sqrt(1+car.envelope.n/100)
      local geometric=.18+uncertainty+min(.28,k*6)
      pad=car.knownEdges and max(reserve*.65,geometric) or max(reserve,geometric)
    end
    local buffer=half+min(pad+min(.4,sweep),(p.l+p.r)*.5-half-.05)
    assert(buffer>=half+.1,'Not enough width for vehicle')
    local dx,dz=b.x-a.x,b.z-a.z
    local norm=sqrt(dx*dx+dz*dz)
    gates[i]={x=p.x,z=p.z,y=p.y,nx=-dz/norm,nz=dx/norm,
      lo=buffer-p.l,hi=p.r-buffer,mid=(p.r-p.l)*.5}
  end
  return gates
end

local function move(p,g,d)
  d=clamp(d,g.lo,g.hi)
  p.x,p.z,p.offset=g.x+g.nx*d,g.z+g.nz*d,d
end

-- Projected coordinate descent on the periodic sum of squared second
-- differences plus a length penalty. Coarse stencils couple adjacent turns,
-- fine ones remove ripple. Reverse sweep direction to reduce ordering bias.
local function solve(gates,n,tension)
  local p={}
  for i=0,n-1 do
    local g=gates[i]
    p[i]={y=g.y}
    move(p[i],g,g.mid)
  end
  for _,stride in ipairs({16,9,5,3,2,1}) do
    local weight=tension*(stride/9)^2
    local denom=6+2*weight
    for k=1,6 do
      local step=k%2==1 and 1 or -1
      for j=0,n-1 do
        local i=(j*step)%n
        local g=gates[i]
        local a,b=p[(i-stride)%n],p[(i+stride)%n]
        local u,v=p[(i-2*stride)%n],p[(i+2*stride)%n]
        local x=((4+weight)*(a.x+b.x)-u.x-v.x)/denom
        local z=((4+weight)*(a.z+b.z)-u.z-v.z)/denom
        move(p[i],g,(x-g.x)*g.nx+(z-g.z)*g.nz)
      end
    end
  end
  return p
end

-- Carry a straight across the timing seam. Fit a common chord through
-- the two bend transitions, with C2 blending at the ends. Reject shortcuts
-- outside any cross-section or with added length / excess local curvature.
local function linkStraights(p,gates,n)
  local edge
  for i=0,n-1 do if abs(p[i].k)>.0025 then edge=i break end end
  if not edge then return 0 end
  local count=0
  local function link(a,b)
    if b-a<90 then return end
    -- Slide both anchors to match the incoming and outgoing tangents.
    -- This avoids a second S-bend where the chord replaces the old path.
    local left,right,loss=a,b,math.huge
    local reach=min(40,math.floor((b-a)*.18))
    for i=a,a+reach do
      local r,q=p[(i-3)%n],p[(i+3)%n]
      for j=b-reach,b do
        local u,v=p[i%n],p[j%n]
        local x,z=v.x-u.x,v.z-u.z
        local m,h=p[(j-3)%n],p[(j+3)%n]
        local cost=(((q.x-r.x)*z-(q.z-r.z)*x)^2+((h.x-m.x)*z-(h.z-m.z)*x)^2)/max(1,x*x+z*z)
        if cost<loss then left,right,loss=i,j,cost end
      end
    end
    a,b=left,right
    local u,v=p[a%n],p[b%n]
    local dx,dz=v.x-u.x,v.z-u.z
    local len=sqrt(dx^2+dz^2)
    if len<145 then return end
    dx,dz=dx/len,dz/len
    local proposed={}
    local original,total=0,0
    local function at(j) return proposed[j] or p[j%n] end
    local function bend(j,old)
      local x,y,z
      if old then x,y,z=p[(j-4)%n],p[j%n],p[(j+4)%n]
      else x,y,z=at(j-4),at(j),at(j+4) end
      local ux,uz=z.x-x.x,z.z-x.z
      return ((x.x-2*y.x+z.x)*uz-(x.z-2*y.z+z.z)*ux)^2/max(.01,ux*ux+uz*uz)
    end
    for j=a,b do
      local g,t=gates[j%n],p[j%n]
      local denom=dx*g.nz-dz*g.nx
      if denom<.96 then return end
      local target=((u.z-g.z)*dx-(u.x-g.x)*dz)/denom
      local w=min(1,min(j-a,b-j)/3)
      w=w*w*w*(10+w*(-15+6*w))
      local offset=t.offset+w*(target-t.offset)
      if offset<g.lo-.0001 or offset>g.hi+.0001 then return end
      local r={y=t.y,k=t.k,ds=t.ds}
      move(r,g,offset)
      proposed[j]=r
      if j>a then
        local prev=at(j-1)
        total=total+sqrt((r.x-prev.x)^2+(r.z-prev.z)^2)
        original=original+p[(j-1)%n].ds
      end
    end
    if total>original+.002 then return end
    local before,after=0,0
    for j=a-3,b+3 do
      local x,y=bend(j,true),bend(j,false)
      if y>max(x*1.05,.025) then return end
      before,after=before+x,after+y
    end
    if after>=before then return end
    for j=a,b do p[j%n]=proposed[j] end
    count=count+1
  end
  local start=edge
  for j=edge+1,edge+n do
    if abs(p[j%n].k)>.0025 then
      link(start,j)
      start=j
    end
  end
  return count
end

-- Estimate time with a backward braking pass supplied by the controller,
-- then a forward acceleration pass across the timing line. Never copy its
-- predicted speeds back into the throttle controller as speed limits.
local function score(t,pace,plan)
  plan(t,pace)
  local p,n,cfg=t.p,t.n,t.vehicle
  local speed=p[0].v
  local time=0
  for i=0,2*n-1 do
    local a,b=p[i%n],p[(i+1)%n]
    local lateral=abs(a.k)*speed*speed/((cfg.lateral or 6.2)*pace)
    local drive=min(cfg.thrust or 3.6,(cfg.specificPower or 240)/max(speed,1))
    local accel=max(0,drive*sqrt(max(0,1-lateral*lateral))-.18-.00038*speed*speed)
    local exit=min(b.v,sqrt(speed*speed+2*accel*a.ds))
    if i>=n then time=time+2*a.ds/(speed+exit) end
    speed=exit
  end
  return time
end

local function choose(t,raw,measure,plan)
  local n,car=t.n,t.vehicle
  local gates=corridor(raw,n,car)
  local best,stats
  local count=0
  local options=car.envelope and {0,.25,1.2,-1,-2} or {0,.25,1.2}
  local smooth
  for _,weight in ipairs(options) do
    local p
    if weight<0 then
      -- Shift the offset profile in either direction, respecting every
      -- cross-section. These are early/late proposals, never forced lines.
      p={}
      local shift=weight==-1 and 4 or -4
      for i=0,n-1 do
        local g=gates[i]
        p[i]={y=g.y}
        move(p[i],g,.5*(smooth[i].offset+smooth[(i+shift)%n].offset))
      end
    else p=solve(gates,n,weight) end
    if weight==0 then smooth=p end
    local links=0
    if measure(p,n) then links=linkStraights(p,gates,n) end
    local margin,peak,delta=math.huge,0,0
    local valid=true
    for i=0,n-1 do
      local a,b,g=p[i],p[(i+1)%n],gates[i]
      local dx,dz=b.x-a.x,b.z-a.z
      local forward=dx*g.nz-dz*g.nx
      if forward<.25 or abs(dx*g.nx+dz*g.nz)>.65*forward then valid=false break end
      -- Centre interval projected onto the normal of the selected path.
      local projection=forward/sqrt(dx*dx+dz*dz)
      a.freeLo,a.freeHi=(g.lo-a.offset)*projection,(g.hi-a.offset)*projection
      margin=min(margin,raw[i].l+a.offset,raw[i].r-a.offset)
      peak=max(peak,abs(a.offset))
      delta=delta+abs(a.offset)
    end
    if valid and measure(p,n) then
      local seconds=car.envelope and Capability.score(p,n,car) or score({n=n,p=p,vehicle=car},.92,plan)
      count=count+1
      if not stats or seconds<stats.time then
        best=p
        stats={links=links,time=seconds,weight=weight,margin=margin-(car.halfWidth or 1),
          mean=delta/n,peak=peak}
      end
    end
  end
  assert(best,'No continuous racing line within track edges')
  stats.candidates=count
  return best,stats
end
local floor=math.floor
local function dist(a,b) return sqrt((a.x-b.x)^2+(a.z-b.z)^2) end
local function check(v)
  assert(type(v)=='number' and v==v and abs(v)<1e7,'Invalid track data')
  return v
end

local function measure(line,n)
  for i=0,n-1 do
    local a,p,b=line[(i-4)%n],line[i],line[(i+4)%n]
    p.ds=dist(p,line[(i+1)%n])
    p.k=2*((p.x-a.x)*(b.z-p.z)-(p.z-a.z)*(b.x-p.x))/max(.01,dist(a,p)*dist(p,b)*dist(a,b))
    if p.ds<=.1 or p.ds>=10 or abs(p.k)>=.25 then return false end
  end
  return true
end

-- sample(s) is a provider of metric cross-sections, independent of the SDK.
function R.build(length, sample, vehicle, plan)
  assert(check(length)>400 and length<30000,'Closed circuit required')
  local n=floor(length/1.8+0.5)
  local raw={}
  for i=0,n-1 do
    local x,z,l,r,y=sample(i/n)
    raw[i]={x=check(x),z=check(z),l=check(l),r=check(r),y=y and check(y)}
  end
  for i=0,n-1 do
    local a,p,b=raw[(i-1)%n],raw[i],raw[(i+1)%n]
    local d=dist(a,b)
    assert(d>0.1 and d<18 and dist(p,b)<10,'Discontinuous track spline')
  end
  local t={n=n,step=length/n,length=length,vehicle=vehicle}
  if vehicle and vehicle.referenceOnly then
    -- Preserve the supplied spline itself, including legal kerb use.
    -- Never clamp it to the optimised corridor or import a speed trace.
    local margin=math.huge
    for i=0,n-1 do
      local p=raw[i]
      assert(p.l>0 and p.r>0 and p.l<100 and p.r<100,'Missing or invalid track edges')
      local half=vehicle.halfWidth or 1
      p.offset,p.freeLo,p.freeHi=0,min(0,half-p.l),max(0,p.r-half)
      margin=min(margin,p.l-half,p.r-half)
    end
    assert(measure(raw,n),'Invalid reference spline')
    t.p,t.line=raw,{reference=true,candidates=1,weight=0,time=0,mean=0,peak=0,margin=margin}
    t.fixedLine=true
  else
    t.p,t.line=choose({n=n,vehicle=vehicle or {}},raw,measure,plan)
  end
  -- Keep cross-session pace and risks specific to this discretized path.
  local id=n
  for i=0,n-1 do
    id=(id*131+floor(t.p[i].offset*10+.5))%2147483647
  end
  t.line.id=tostring(id)
  return t
end

return R
