-- Offline hypothesis test. SI units. No SDK data or simulator controls.
-- Each station describes the following short segment. The caller supplies
-- a vehicle capability estimate and an independent local surface estimate.
local M={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt

-- Limits are effective, not individual tyre forces. Power/mass and tyre
-- traction are separate bottlenecks. No inference of downforce from rpm.
function M.room(car,p,v)
  local q=p.surface or 1
  local y=q*(car.lateral+car.aero*v*v)
  local use=abs(p.k)*v*v/y
  local share=sqrt(max(0,1-use*use))
  return min(car.power/max(v,.1),q*car.drive*share),q*car.brake*share,use
end

-- Conservative short-segment estimate using the faster end for both
-- lateral demand and power. Bisection solves v_hi^2-v_lo^2 <= 2 a ds.
local function reachable(car,p,lo,hi,braking)
  if lo>=hi then return hi end
  local base=lo*lo
  local function ok(v)
    local acc,dec,use=M.room(car,p,v)
    return use<=1+1e-9 and v*v-base<=2*p.ds*(braking and dec or acc)
  end
  if ok(hi) then return hi end
  for j=1,24 do
    local mid=(lo+hi)*.5
    if ok(mid) then lo=mid else hi=mid end
  end
  return lo
end

-- Only compare paths with a common entry and common downstream exit speed.
-- No penalty constants for corner names, racing lines, curbs, or car class.
function M.time(car,path,entry,exit)
  assert(car.power>0 and car.lateral>0 and car.drive>0 and car.brake>0
    and car.aero>=0 and entry>0 and exit>0 and #path>0)
  local n=#path
  local v={[1]=entry,[n+1]=exit}
  for i,p in ipairs(path) do
    if p.legal~=true then return nil,'boundary' end
    if p.surface==nil then return nil,'unknown-surface' end
    assert(p.ds>0 and p.ds<=5 and p.surface>0 and abs(p.k)<math.huge)
    local inv=abs(p.k)-p.surface*car.aero
    local cap=inv>0 and sqrt(p.surface*car.lateral/inv) or math.huge
    v[i],v[i+1]=min(v[i] or math.huge,cap),min(v[i+1] or math.huge,cap)
  end
  for i=n,1,-1 do
    -- Pure straight-line braking gives a finite upper bound.
    local p=path[i]
    local hi=min(v[i],sqrt(v[i+1]^2+2*p.ds*p.surface*car.brake))
    v[i]=reachable(car,p,v[i+1],hi,true)
  end
  if v[1]<entry-1e-5 then return nil,'entry' end
  local t=0
  for i,p in ipairs(path) do
    v[i+1]=reachable(car,p,v[i],v[i+1],false)
    t=t+2*p.ds/(v[i]+v[i+1])
  end
  if v[n+1]<exit-1e-5 then return nil,'exit' end
  return t,v
end
return M
