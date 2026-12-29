-- Local lateral guidance, metres relative to the nominal racing line.
-- The planner supplies a vehicle-centre interval, never a lap verdict.
local C={}
local Line=require('./line_search')
local min,max,abs=math.min,math.max,math.abs
local function clamp(x,l,h) return min(h,max(l,x)) end

-- Receding cubic in lateral offset. Start at the actual car pose and
-- arrive parallel at a free terminal offset. Each corridor sample gives
-- an interval for that single unknown, so there is no iterative solver.
local function replan(d,c,i,look,drift,span)
  -- Keep the out-lap calibration approach unchanged. An unscored
  -- departure here would alter the initial response model of the run.
  if not (d.firstLine or d.lastCross) or d.t.policy~='self' or c.v<8 or c.out~=0 or c.pit or c.unstable or c.override
      or d.gap or d.recovery or d.finishing or d.stopAfter or d.discontinuity
      or abs(d.beta or 0)>.055 or abs(drift)>.22*c.v then return end
  local p,n=d.t.p,d.t.n
  local e=d.error
  if e<p[i].freeLo or e>p[i].freeHi then return end
  local reach=max(look*1.8,c.v*1.25)
  local tangent=drift/c.v
  local function terms(s)
    local u=min(1,s/reach)
    local w=u*u*(3-2*u)
    return (1-w)*e+tangent*s*(1-u)^2,w
  end
  local lo,hi=-math.huge,math.huge
  local j,s=i,0
  local a,b=p[i],p[(i+1)%n]
  local u=clamp(((c.x-a.x)*(b.x-a.x)+(c.z-a.z)*(b.z-a.z))/(a.ds*a.ds),0,1)
  s=-u*a.ds
  repeat
    s=s+p[j].ds
    j=(j+1)%n
    if j==i or not p[j].freeLo then return end
    local origin,w=terms(s)
    if w>.00001 then
      lo=max(lo,(p[j].freeLo-origin)/w)
      hi=min(hi,(p[j].freeHi-origin)/w)
    elseif origin<p[j].freeLo or origin>p[j].freeHi then return end
    if lo>hi then return end
  until s>=reach+look*.5
  local origin,w=terms(look)
  lo=max(lo,(e-span-origin)/w)
  hi=min(hi,(e+span-origin)/w)
  if lo>hi then return end
  -- Integrated squared lateral acceleration favours carrying the existing
  -- course. Blend with the next learned exit, excluding unconfirmed trials.
  local m=d.trials and d.trials.practice
  local ref=0
  if m and m.paths and not d.dirty and (not d.mixed or d.verifiedClock) and not d.trials.disabled
      and (d.trials.ready or d.trials.restore) and not d.trials.paused and not d.changed then
    ref=Line.shape(m,(c.s*d.t.length+reach)%d.t.length,true)
  end
  local carry=e+.5*reach*tangent
  local goal=clamp(.55*carry+.45*ref,lo,hi)
  return origin+w*goal
end

function C.aim(d,c,i,last,look,tx,tz)
  local p,n=d.t.p,d.t.n
  local e=d.error
  d.lineOffset,d.lineRequest,d.routeModel,d.parallel,d.replanned=0,0,nil,nil,nil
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
  local t=d.trials
  -- A legal, settled parallel line need not cross the nominal line to
  -- regain experience. Do not bypass a rescue or a closing edge.
  local settled=t and t.practice and t.ready and not t.disabled and not t.paused and c.out==0
    and not d.dirty and not d.recovery and not d.gap and not c.unstable and not c.override
    and not d.finishing and not d.stopAfter and not d.changed and not c.pit
    and (not d.mixed or d.verifiedClock) and abs(d.beta or 0)<.04 and (d.slip or 0)<1.03
    and abs(drift)<1 and e>=a.freeLo and e<=a.freeHi
  if settled and (d.merging or abs(e)>1.6) then
    local j,travel=i,0
    repeat
      local projected=e+drift*travel/max(4,c.v)
      if projected<p[j].freeLo or projected>p[j].freeHi then settled=false break end
      travel=travel+p[j].ds
      j=(j+1)%n
    until travel>=look or j==i
    if settled then d.parallel=true d.merging=nil end
  end
  if (abs(e)<=1.6 or d.parallel) and not d.merging then
    -- A change of experiment stage must not change the baseline steering.
    if t and t.practice and (t.ready or t.restore) and not t.disabled and not t.paused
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
      local here,target=0,0
      if t.ready and t.practice.paths and (next(t.practice.paths) or t.practice.route and t.practice.route.phase==2)
          and not d.gap and not d.recovery then
        d.routeModel=t.practice
        here=Line.shape(t.practice,c.s*d.t.length)
        target=Line.shape(t.practice,(c.s*d.t.length+look)%d.t.length,false,c.s*d.t.length+look>=d.t.length)
      end
      local offset=clamp(target+(e-here)*retain,lo,hi)
      -- Log the preview command in its own frame of reference, before
      -- corridor clipping. The vehicle position is measured at the car.
      d.lineRequest=target-here*retain
      d.lineOffset=offset-clamp(e*retain,lo,hi)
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
  local offset=replan(d,c,i,look,drift,span)
  if offset then d.replanned=true
  else offset=clamp(e+clamp(-e,-span,span),lo,hi) end
  a,b=p[last],p[(last+1)%n]
  d.merging=true
  d.aimOffset=offset
  d.pathError=e-offset
  return tx-(b.z-a.z)*offset/a.ds,tz+(b.x-a.x)*offset/a.ds
end
return C
