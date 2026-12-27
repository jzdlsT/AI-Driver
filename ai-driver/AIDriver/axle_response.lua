-- Short-term engineering observer. Infer steering response and driveline
-- anomalies, never wheel loads or a coefficient of friction.
local A={}
local abs,max,min=math.abs,math.max,math.min
local function unit(x) return max(0,min(1,x)) end

function A.snapshot(t)
  local fixed={}
  for k,b in pairs(t.steering or {}) do fixed[k]={gain=b.gain,n=b.n} end
  return fixed
end

function A.observe(t,f,a,yaw,accel,reverse)
  local r={ready=false,front=0,rear=0,transfer=0}
  if not yaw or reverse or #a<4 then return r end
  local first,last=a[1],a[#a]
  local mean,lo,hi,active=0,1,0,false
  for _,v in ipairs(a) do
    local u=abs(v.steer)
    mean=mean+u/#a
    lo,hi=min(lo,u),max(hi,u)
    active=active or v.trial
  end
  if mean<.015 or lo<mean*.45 or hi-lo>mean*.65 then return r end
  -- A signed, lagged acceleration cue. A pressure release changes the
  -- fore/aft tendency before the whole rolling window has caught up.
  local mid=a[math.ceil(#a/2)]
  local recent=(last.v-mid.v)/(last.time-mid.time)
  r.transfer=max(-1,min(1,-(.6*accel+.4*recent)/9.81))
  local gain=yaw/(mean*(first.v+last.v)*.5)*(last.steer<0 and -1 or 1)
  local band=math.floor(last.v/12)
  t.steering=t.steering or {}
  local b=t.steering[band]
  -- Learn the usual signed turn response only in settled unassisted
  -- motion. No moving calibration during a reference/trial/reference set.
  if not active and (not t.active or t.active.phase~=2) and abs(accel)<3 and hi-lo<mean*.2
      and last.brake<.05 and abs(yaw)>.035 and abs(yaw)<.55
      and (not b or last.time-b.time>=.25) then
    if not b then b={gain=gain,n=0} t.steering[band]=b end
    local delta=gain-b.gain
    if b.n<4 or abs(delta)<abs(b.gain)*.45 then
      b.n,b.time=b.n+1,last.time
      b.gain=b.gain+delta/min(b.n,24)
    end
  end
  if t.model and t.fixedSteering then b=t.fixedSteering[band] end
  if not b or b.n<4 or abs(b.gain)<.0001 then return r end
  local ratio=gain/b.gain
  local noise=.12+(hi-lo)/mean*.4
  r.ready=true
  r.front=unit((1-ratio-noise)/.6)
  r.rear=unit((ratio-1-noise)/.6)
  if ratio<0 then r.rear=1 end
  -- In a connected gear, excess rev growth is only a driven-axle cue.
  -- Unknown or all-wheel drive does not identify the slipping axle.
  if first.rpm and last.rpm and first.rpm>0 and last.gas>.15 then
    local growth=last.rpm*first.v/(first.rpm*last.v)-1
    local surge=unit((growth-.018)/.07)
    if f.driveLayout=='RWD' then r.rear=max(r.rear,surge)
    elseif f.driveLayout=='FWD' then r.front=max(r.front,surge) end
  end
  r.room=(1-r.front)*(1-r.rear)
  return r
end

-- Shift release earlier only while pressure and indicated speed are
-- already falling. Veto a deteriorating yaw response on the next tick.
function A.room(d,c,b,reserve)
  local t=d.trials
  local f=t and t.feedback
  local a=f and f.axles
  if not a or not a.ready or t.paused or t.disabled or not t.ready
    or d.time<f.time or d.time-f.time>.15 or f.gear~=c.gear
    or f.steer*d.steer<=0 or abs(d.steer-f.steer)>.025
    or c.pit or c.override or c.disconnected or c.assisted or c.out~=0
    or d.urgent or d.locked or d.shift or d.shiftFault or d.dirty or d.changed or d.mixed
    or d.gap or d.resumeTime or d.merging or d.recovery or d.finishing or d.stopAfter
    or d.wheelShock or (d.gapTime or 0)>0 or d.previewScale<1 or (d.slip or 0)>=1
    or abs(d.beta or 0)>.035 or abs(d.error or 0)>.85 or (d.diverging or 0)>.4
    or not c.actualBrake or c.actualBrake<.04 or abs(d.brake-c.actualBrake)>.12
    or (c.actualGas or 0)>.02 or b<.05 or b>d.brake+.01+min(.035,f.released*.4) or f.accel>=-1
    or a.front>.45 or a.rear>.35 or (d.decelGap or 0)>0 then return 0 end
  local falling=max(f.released,d.brake-b)
  local available=b*unit(reserve)
  if d.entryDecel then
    -- Compare gross indicated deceleration to gross remaining demand.
    -- Pay for speed quantisation and a growing forecast deficit. Only
    -- test the fraction which could be recovered by the present brakes.
    local need=d.entryDecel
    local surplus=-f.accel-need-.28/f.span
    local recovery=(d.available052 or 0)-need
    local margin=min(surplus,recovery)+min(0,reserve)*.5
    available=min(b,max(0,margin)/max(1,d.stopping))
  end
  return available*a.room*unit(falling/.025)*unit(a.transfer*2)
end
return A
