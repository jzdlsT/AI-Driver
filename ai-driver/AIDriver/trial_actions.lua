-- Local experimental perturbations. Inputs are the existing controller
-- proposals, never a stored speed curve. Protection and slew limits follow.
local Axle=require('./axle_response')
local P={}
local R=require('./response')
local min,max,abs=math.min,math.max,math.abs
function P.preview(z,delay)
  if z and (z.kind=='point' or z.kind=='joint') and z.x<0 then
    z.used=true
    return max(.15,delay-z.step*(z.kind=='joint' and .25 or 1))
  end
  return delay
end
function P.pedals(z,d,c,g,b,reserve,brake)
  if not z or c.pit or d.locked or d.finishing or c.override then return g,b end
  local x=z.x/z.speed
  if z.kind=='carry' then
    if x<-.15 or x>.85 or z.gear~=c.gear or g>0 then return g,b end
    local room=Axle.room(d,c,b,reserve)
    local delta=room*min(1,z.step)*math.sin(math.pi*(x+.15))^.5
    if delta>.0001 then
      b=b-delta
      z.used=true
      d.gasTest=d.probe==z and 'carry' or 'carry-reuse'
    end
  elseif z.kind=='light' and b>0 and b<.28 and reserve>0 and (d.utilization or 0)<1 and x>-.25 then
    b=b*(1-min(1,z.step))
    z.used=true
  elseif (z.kind=='build' or z.kind=='joint') and b>.04 and x>-.35 and x<1.35 then
    -- Move pressure forward, fading the experiment as the car turns.
    local room=max(0,1-(d.utilization or 0)^2)
    local new=min(brake/d.stopping,b*(1+z.step*room*min(1,(1.35-x)/.85)))
    if new>b+.0001 then z.used=true b=new end
  elseif z.kind=='peak' and x>.15 and x<1.3 and b>.25 and d.brake>.20
      and reserve>0 and abs(b-d.brake)<.08 then
    -- Test a lower plateau separately from moving brake onset or release.
    b=b*(1-z.step*min(1,reserve/2))
    z.used=true
  elseif z.kind=='release' and b>.02 and d.brake>b and x>.3 and reserve>0 then
    -- Earlier release only while the forecast still has room.
    local weight=min(1,abs(d.steer)*10)*min(1,reserve/2)
    if weight>.02 then b=b*(1-z.step*weight) z.used=true end
  elseif z.kind=='gas' and b==0 and g>=0 and g<.99 and x>-.25
      and x<1.25 and z.gear==c.gear and not d.committed and not d.gap
      and (c.out or 0)==0 and not c.disconnected and not d.mixed and not d.merging
      and (d.slip or 0)<1 and abs(d.error or 0)<.85 and (d.diverging or 0)<.5
      and reserve>0 and c.spin<.09 and not c.assisted and abs(d.beta or 0)<.04 then
    if d.shift or d.dirty or d.resumeTime or d.shiftFault or d.recovery or (d.release or 0)>0
      or (c.actualBrake or 0)>.02 or (d.brake or 0)>.02 then
      z.denied='transition' return g,b
    end
    local step=z.step
    if g<=.02 then
      if not d.thrust or not d.utilization or not d.previewScale
          or d.previewScale<1 or d.utilization>=1 or (d.rawBrake or 0)>0
          or (d.need052 or 0)>1.6 or (d.gapTime or 0)>0 then
        z.denied='coast-guard' return g,b
      end
      -- Limit incremental acceleration to the recoverable margin.
      step=min(step,reserve*math.sqrt(1-d.utilization^2)/max(.1,d.thrust))
    end
    local new=min(1,g+step*min(1,reserve*2))
    if new>g+.0001 then g=new z.used=true end
  end
  return g,b
end

-- Compare actual adjacent gear response at the same indicated speed.
-- A shift costs time. Whole-window timing includes interruption, engine
-- braking, traction and any need to shift back before the next corner.
function P.up(z,d,c,normal)
  if not z or z.kind~='up' or c.gear>=(c.count or 1) or z.gear~=c.gear or z.shifted then return normal end
  if c.rpm<c.limiter*(normal-abs(z.step)-.025) then return normal end
  if not z.threshold then
    local cfg=d.t.vehicle
    local delta,spread=R.contrast(d.trials.model,math.floor(c.v*3.6+.5),
      c.gear,c.gear+1,d.steer,cfg.thrust)
    local step=z.step
    if delta and abs(delta)>spread then step=delta>0 and abs(step) or -abs(step) end
    z.delta,z.noise=delta,spread
    -- Never move a test beyond the limiter guard.
    z.threshold=max(.80,min(.985,normal-step))
  end
  if c.rpm>=min(z.threshold,normal)*c.limiter and c.rpm<max(z.threshold,normal)*c.limiter
      and c.gas>.22 and c.brake<.02
      and c.spin<.12 and c.v>4 then z.used=true end
  return z.threshold
end
function P.hold(z,c)
  if not z or z.kind~='down' or z.gear~=c.gear then return false end
  -- Do not hold a dying engine through a slow hairpin.
  if c.rpm<.34*c.limiter or c.v<6 then return false end
  z.used=true
  return true
end
return P
