-- Engineering feedback only. No checkpoint, SDK, track names or lap targets.
local A={}
local abs,min,max=math.abs,math.min,math.max
local function unit(x) return min(1,max(0,x)) end

-- As steering latency becomes important, increase the time available
-- to converge. Use the full original aim distance through real bends.
function A.guide(d,c,i,dt,normal)
  local t=d.t
  -- Blend in when the normal preview becomes short in time at high speed.
  local fast=unit((.40-normal/max(1,c.v))/.08)
  -- Also respond below this speed when recent rotation is already
  -- appreciable on a straight. No correction for a settled heading.
  if c.v>35 and abs((d.yaw or 0)-c.v*(t.p[i].k or 0))>.025 then
    d.unsettled=.55
  else d.unsettled=max(0,(d.unsettled or 0)-dt) end
  fast=max(fast,unit(d.unsettled*2)*unit((c.v-35)/10))
  local reach=max(normal,c.v*.61)
  local bend=0
  if fast>0 then
    for j=0,math.ceil(reach/t.step) do
      local p=t.p[(i+j)%t.n]
      local w=unit((reach-j*t.step)/max(.01,reach-normal))
      bend=max(bend,(p.turn or abs(p.k or 0))*w)
    end
  end
  local weight=fast*unit(1-bend*c.v*c.v/5)
  -- Release the extra preview before it can look across an apex.
  local prior=d.longView or weight
  if d.gap or dt>.12 then prior=weight d.hx=nil end
  d.longView=min(weight,prior+dt*2)
  if d.hx and dt>.0001 and dt<=.12 then
    local yaw=(d.hx*c.fz-d.hz*c.fx)/dt
    d.yaw=(d.yaw or 0)+(yaw-(d.yaw or 0))*(1-math.exp(-dt/.047))
  else d.yaw=0 end
  d.hx,d.hz=c.fx,c.fz
  d.look=normal+(reach-normal)*d.longView
  return d.look
end

-- Solve the force balance continuously through the lift boundary.
-- Blend to zero before committing the brake on a substantial approach.
function A.drive(spare,loss,engine,thrust,approach)
  local g=unit((spare+loss+engine)/max(.1,thrust+engine))
  if approach then g=g*unit((spare-.65)/max(1,loss+engine)) end
  return g
end

-- Lead compensation against rotation relative to the local tangent.
-- Never oppose a commanded corner merely because yaw rate is nonzero.
function A.damp(d,c,i,demand,cfg)
  local residual=(d.yaw or 0)-c.v*(d.t.p[i].k or 0)
  local trim=(d.longView or 0)*residual*.085/(cfg and cfg.lock or .52)
  d.yawTrim=max(-.045,min(.045,trim))
  return demand-d.yawTrim
end

function A.reset(d)
  d.hx,d.longView,d.decelWindow,d.decelGap,d.measured=nil,nil,nil,nil,nil
  d.responseError,d.pressureWindow=nil,nil
  d.look,d.yawTrim,d.urgent,d.unsettled,d.yaw=nil,nil,nil,nil,nil
end

-- Measure the achieved change in indicated speed over one continuous
-- braking episode, even across a short unintended pressure dropout.
function A.feedback(d,c,dt,q,strong,need,spare)
  d.urgent=false
  d.need052=need
  if not strong or not d.committed or dt>.12 or c.v<10 or c.out~=0 or abs(d.beta or 0)>=.03 or
      d.gap or d.locked or d.mixed or c.assisted or c.override or c.pit or c.disconnected then
    d.decelWindow,d.decelGap,d.measured=nil,nil,nil
    return 0
  end
  local v=math.floor(c.v*3.6+.5)/3.6
  local w=d.decelWindow
  if not w then
    d.decelWindow={v=v,time=0}
    return 0
  end
  w.time=w.time+dt
  if w.time>=.30 then
    local dec=(w.v-v)/w.time
    d.measured=dec
    local required=max(0,(v*v-q.corner)/(2*max(5,q.at)))
    -- The first window includes actuator buildup. A mild miss needs
    -- corroboration, a near absence of deceleration does not.
    local gap=max(0,required-dec-.28/w.time)
    d.decelGap=(dec<required*.35 or dec<required*.65 and (w.last or 0)>0) and gap or 0
    w.last=gap
    w.time,w.v=0,v
  end
  -- Recompute remaining work every tick. No minimum pedal pressure.
  -- Compensation must fit inside the existing combined force envelope.
  -- A change of curvature or driving into the combined-load limit
  -- invalidates a straight-line pressure correction.
  local room=(d.available052 or d.stopping)-need
  d.urgent=spare<min(3,d.decelGap or 0) and (d.decelGap or 0)>0 and room>0
    and (d.utilization or 0)<.75 and q.at>v*.6
  if not d.urgent then return 0 end
  return min(room,.22*d.stopping,d.decelGap*.55)*unit(need/3)
end
-- Safety is independent of learning. Count recovery starts, not frames.
-- Require separate attempts and a substantial trip between events.
function A.repeatStop(d,c)
  local entered=d.recovery and not d.inRescue
  d.inRescue=d.recovery~=nil
  if not entered or d.finishing or d.pit or d.mixed or d.gap or c.override then return false end
  local L=d.t.length
  local at=c.s*L
  d.rescues=d.rescues or {}
  for j=#d.rescues,1,-1 do
    local h=d.rescues[j]
    local diff=d.lap-h.lap
    if diff>2 or diff<0 then table.remove(d.rescues,j)
    elseif diff>0 and d.time-h.time>10 and abs((at-h.at+L/2)%L-L/2)<min(80,L*.10) then
      return true
    end
  end
  d.rescues[#d.rescues+1]={at=at,lap=d.lap,time=d.time}
  return false
end
return A
