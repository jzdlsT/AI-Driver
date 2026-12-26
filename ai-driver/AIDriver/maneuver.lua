-- Off-line single-car maneuvers. All distances in metres. No global route,
-- drivetrain or simulator state is read here.
local M={}
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
local function clip(v,a,b) return max(a,min(b,v)) end
local function target(t,j,offset)
  local p,q=t.p[j],t.p[(j+1)%t.n]
  return p.x-(q.z-p.z)*offset/p.ds,p.z+(q.x-p.x)*offset/p.ds
end

-- Select a shallow forward merge, keep the anchor until reached. Do not
-- commit to a new side while clearing a barrier or backing up.
function M.rejoin(d,c,i,r,alignment,offset,tx,tz)
  if r.reverse~=0 or r.exit or r.front<4.5 or c.unstable or alignment<.15 then
    r.anchor=nil
    return tx,tz
  end
  local t=d.t
  local function bearing(x,z)
    local dx,dz=x-c.x,z-c.z
    return dx*c.fx+dz*c.fz,-dx*c.fz+dz*c.fx
  end
  local a=r.anchor
  if a then
    local f,s=bearing(a.x,a.z)
    if f>max(5,c.v*.48) and abs(s)<f*.85 and abs(offset)>2 then return a.x,a.z end
    r.anchor=nil
  end
  if offset<2 and c.v<8 then return tx,tz end
  local best=math.huge
  local reach=clip(7+offset*1.25+c.v*.60,8,48)
  for _,scale in ipairs({.72,1,1.4}) do
    local n=max(2,math.floor(reach*scale/t.step+.5))
    local j=(i+n)%t.n
    local p=t.p[j]
    local lateral=0
    if p.freeLo and p.freeHi then
      lateral=clip(d.error*.55,p.freeLo*.64,p.freeHi*.64)
    end
    local x,z=target(t,j,lateral)
    local f,s=bearing(x,z)
    local q=t.p[(j+1)%t.n]
    local arrival=abs((q.x-p.x)*(z-c.z)-(q.z-p.z)*(x-c.x))/(p.ds*max(1,sqrt(f*f+s*s)))
    if f>4 and (not c.y or not p.y or abs(c.y-p.y)<3+f*.22) then
      local cost=abs(s)/f+arrival+.38*abs(scale-1)
      if cost<best then best=cost r.anchor={x=x,z=z} end
    end
  end
  if r.anchor then return r.anchor.x,r.anchor.z end
  return tx,tz
end

-- A finish is a controlled stop. Choose a reachable side only on a clear
-- straight. Otherwise preserve the current lane within the common corridor.
function M.stop(d,c,i,aligned)
  local t=d.t
  if c.unstable or c.out==4 or aligned<.65 or c.v<.9 then return 0 end
  local look=clip(c.v*.48+5,6,26)
  local steps=math.max(2,math.floor(look/t.step+.5))
  local lo,hi,straight=-math.huge,math.huge,true
  local far=math.ceil(min(85,look+c.v*c.v/7)/t.step)
  for h=0,far do
    local p=t.p[(i+h)%t.n]
    if not p.freeLo then return 0 end
    if abs(p.k)>.002 then straight=false end
    if h<=steps then lo,hi=max(lo,p.freeLo),min(hi,p.freeHi) end
  end
  local j=(i+steps)%t.n
  local p=t.p[j]
  if not d.stopSide then
    local middle=(lo+hi)*.5
    d.stopSide=d.error>=middle and 1 or -1
  end
  local preferred=d.error
  if straight and aligned>.99 and c.out==0 and c.v>5 and hi-lo>2 then
    local side=d.stopSide==1 and hi-.6 or lo+.6
    local step=.5*1.35*(look/c.v)^2
    preferred=preferred+clip(side-preferred,-step,step)
  end
  -- A tightening bend may have no common offset at both ends.
  if lo>hi then lo,hi=p.freeLo,p.freeHi end
  local x,z=target(t,j,clip(preferred,lo,hi))
  local f=(x-c.x)*c.fx+(z-c.z)*c.fz
  if f<1 then return 0 end
  local s=-(x-c.x)*c.fz+(z-c.z)*c.fx
  local cfg=t.vehicle or {}
  local delta=math.atan(2*(cfg.wheelbase or 2.5)*s/(f*f+s*s))
  return clip(delta/(cfg.lock or .52),-.65,.65)
end
return M
