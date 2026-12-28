-- Local lateral guidance, metres relative to the nominal racing line.
-- The planner supplies a vehicle-centre interval, never a lap verdict.
local C={}
local min,max,abs=math.min,math.max,math.abs
local function clamp(x,l,h) return min(h,max(l,x)) end

function C.aim(d,c,i,last,look,tx,tz)
  local p,n=d.t.p,d.t.n
  local e=d.error
  d.pathError,d.aimOffset,d.diverging=e,0,0
  if not p[i].freeLo then return tx,tz end
  local a,b=p[i],p[(i+1)%n]
  -- Outward velocity relative to the local track tangent. A parallel
  -- trajectory, regardless of offset, supplies no evidence of lost grip.
  local drift=((b.x-a.x)*c.fz-(b.z-a.z)*c.fx)/a.ds*c.v
  local outside=e>0 and 1 or -1
  if abs(e)>.45 and drift*outside>0 and d.steer*outside<0 then
    d.diverging=drift*outside
  end
  if abs(e)<=1.6 and not d.merging then
    local t=d.trials
    if t and t.practice and t.practice.searching and (t.ready or t.restore) and not t.disabled and not t.paused
        and c.out==0 and not c.pit and not d.changed and not d.dirty and (not d.mixed or d.verifiedClock)
        and not d.finishing and not d.stopAfter and not c.override then
      -- Follow the broad entry/apex/exit shape. Keep part of a parallel
      -- displacement if it also fits the next turn. Never push toward an edge.
      local lo,hi=a.freeLo,a.freeHi
      local j=i
      local distance=0
      repeat
        lo,hi=max(lo,p[j].freeLo),min(hi,p[j].freeHi)
        distance=distance+p[j].ds
        j=(j+1)%n
      until distance>=look+c.v*.6 or j==i
      local retain=.65*(t.restore or 1)/(1+(drift*look/max(4,c.v))^2)
      local offset=clamp(e*retain,lo,hi)
      a,b=p[last],p[(last+1)%n]
      d.aimOffset,d.pathError=offset,e-offset
      return tx-(b.z-a.z)*offset/a.ds,tz+(b.x-a.x)*offset/a.ds
    end
    return tx,tz
  end
  if abs(e)<.15 then d.merging=nil return tx,tz end
  local lo,hi=-math.huge,math.huge
  local j=i
  repeat
    lo,hi=max(lo,p[j].freeLo),min(hi,p[j].freeHi)
    if j==last then break end
    j=(j+1)%n
  until j==i
  -- Pure pursuit implies ay ~= 2 v^2 * lateral_change / look^2.
  -- Limit extra steering for a merge, retaining curvature steering.
  local time=look/max(4,c.v)
  local budget=max(.6,((d.t.vehicle.lateral or 6.2)*c.grip-abs(c.lat or 0))*.55)
  local span=min(look*.38,.5*budget*time*time)
  local offset=clamp(e+clamp(-e,-span,span),lo,hi)
  a,b=p[last],p[(last+1)%n]
  d.merging=true
  d.aimOffset=offset
  d.pathError=e-offset
  return tx-(b.z-a.z)*offset/a.ds,tz+(b.x-a.x)*offset/a.ds
end
return C
