-- Engineering experiments and session-only changes. No position, tyre
-- telemetry or simulator labels in the persistent driver response model.
local M={}
local min,max,abs=math.min,math.max,math.abs
local function dist(s,at,L) return (s-at+L/2)%L-L/2 end

function M.accept(m,z)
  if z.kind~='carry' and z.kind~='gas' and z.kind~='exit' and z.kind~='line' and z.kind~='up' and z.kind~='down' and z.kind~='rotate' then return end
  if z.kind=='up' and not z.threshold then return end
  local item={at=z.at,speed=z.speed,kind=z.kind,gear=z.gear,step=z.step,threshold=z.threshold}
  for key,a in pairs(m.policies) do
    if (a.kind==z.kind or (a.kind=='gas' or a.kind=='exit') and
      (z.kind=='gas' or z.kind=='exit') or (a.kind=='rotate' or a.kind=='down') and
      (z.kind=='rotate' or z.kind=='down')) and abs(dist(a.at,z.at,m.length))<z.speed*2 then
      m.policies[key]=nil
    end
  end
  m.policies[z.key]=item
  m.log(('repeat site=%s speed=%.2f change=%.4f'):format(z.key,z.speed,z.threshold or z.step))
end

-- Only reuse a twice-confirmed lift experiment with a comparable approach.
-- Re-run all live load, braking and stability checks on every frame.
function M.gas(d,c)
  if not d.corner or not c.s or d.mixed or d.recovery or d.gap or d.changed or d.merging or d.dirty
    or d.finishing or d.probe or (d.trials and (d.trials.active or d.trials.disabled or d.trials.paused)) then return end
  local m=d.corner
  for _,a in pairs(m.policies) do
    if ((a.kind=='carry' and (d.rawBrake or 0)>0) or ((a.kind=='gas' or a.kind=='exit') and (d.rawBrake or 0)==0)) and a.gear==c.gear and abs(c.v-a.speed)<max(3,a.speed*.14) then
      local x=dist(c.s*m.length,a.at,m.length)
      if x> -a.speed*.25 and x<a.speed*1.25 then
        a.x=x
        return a
      end
    end
  end
end

function M.gear(d,c)
  if not d.corner or not c.s or d.mixed or d.recovery then return end
  local m=d.corner
  local closest,best=math.huge
  for _,a in pairs(m.policies) do
    if (a.kind=='rotate' or a.kind=='down' or a.kind=='up') and a.gear==c.gear then
      local x=dist(c.s*m.length,a.at,m.length)
      if x> -a.speed*.85 and x<a.speed*(a.kind=='down' and 3.8 or .6)
        and abs(c.v-a.speed)<max(4,a.speed*.25) and abs(x)<closest then
        closest,best=abs(x),a
      end
    end
  end
  return best
end

-- Offset a forward aim point smoothly. Do not move through an unknown edge
-- or cut across a closed branch. Intersect all available centre intervals.
function M.aim(d,c,i,last,look,x,z)
  local m=d.corner
  if not m or d.merging or d.mixed or c.out>0 or abs(d.error)>1.25 then return x,z end
  local p,n=d.t.p,d.t.n
  local s=c.s*m.length+look
  local function weight(a)
    local u=abs(dist(s,a.at,m.length))/max(24,a.speed*1.45)
    if u>=1 then return 0 end
    return (1-u*u)^3
  end
  local offset=0
  for _,a in pairs(m.policies) do
    if a.kind=='line' and abs(c.v-a.speed)<max(6,a.speed*.35) then
      offset=offset+a.step*weight(a)
    end
  end
  local probe=d.probe and d.probe.kind=='line' and d.probe
  local extra=probe and probe.step*weight(probe) or 0
  if offset==0 and extra==0 then return x,z end
  local lo,hi=-math.huge,math.huge
  local j=i
  repeat
    if not p[j].freeLo then return x,z end
    lo,hi=max(lo,p[j].freeLo),min(hi,p[j].freeHi)
    if j==last then break end
    j=(j+1)%n
  until j==i
  if lo>hi then return x,z end
  -- The incoming target already includes any parallel line displacement.
  -- Clip the total displacement, then add just the incremental change.
  local prior=d.aimOffset or 0
  offset=offset+prior
  local target=max(lo,min(hi,offset+extra))
  if probe and abs(target-max(lo,min(hi,offset)))>.045 then probe.used=true end
  local a,b=p[last],p[(last+1)%n]
  d.aimOffset,d.pathError=target,d.error-target
  return x-(target-prior)*(b.z-a.z)/a.ds,z+(target-prior)*(b.x-a.x)/a.ds
end
return M
