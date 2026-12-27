-- Short-lived control history, separate from the engineering trial gate.
-- No world coordinates, tyre data or reference speed in the response estimate.
local Axle=require('./axle_response')
local M={}
local min,max,abs=math.min,math.max,math.abs
local function unit(x) return min(1,max(0,x)) end
function M.observe(t,f)
  local a=t.recent
  t.feedback=nil
  if f.interrupted or f.status~='ok' or f.speed<5 or f.gear<1 then
    t.recent=nil
    return
  end
  local v=math.floor(f.speed*3.6+.5)/3.6
  local last=a and a[#a]
  if not last or last.gear~=f.gear or f.time<=last.time or f.time-last.time>.2 then
    a={}
    t.recent=a
  end
  a[#a+1]={time=f.time,v=v,gear=f.gear,steer=f.steer,gas=f.gas,brake=f.brake,ffb=f.ffb,
    rpm=f.rpm,trial=f.pedalTrial or f.gasTest~=nil,fx=f.forwardX,fz=f.forwardZ,offset=f.offset}
  while #a>1 and f.time-a[1].time>.48 do table.remove(a,1) end
  local first=a[1]
  local dt=f.time-first.time
  if dt<.25 or #a<4 then return end
  -- Estimate speed response to preceding inputs, leaving the newest samples
  -- out of the exposure integral to allow for actuator lag.
  local effort,span,peak,reverse,pressure=0,0,0,false,0
  for i,x in ipairs(a) do
    peak=max(peak,abs(x.steer))
    if x.steer*f.steer<0 and abs(x.steer)>.015 then reverse=true end
    pressure=max(pressure,x.brake)
    local untilTime=min(f.time-.08,a[i+1] and a[i+1].time or f.time)
    if untilTime>x.time then
      local h=untilTime-x.time
      effort=effort+h*x.gas
      span=span+h
    end
  end
  local accel=(v-first.v)/dt
  local open=peak-abs(f.steer)
  local added=abs(f.steer)-abs(first.steer)
  local feel=first.ffb and f.ffb and abs(f.ffb-first.ffb) or 0
  local mean=effort/max(.001,span)
  local expected=max(.1,mean*(f.drive or 0))
  local noise=1/(3.6*dt)
  local trust=unit((accel+noise)/(expected+noise))
  local weight=trust*(1+open/max(.02,peak))/(1+feel+max(0,added)/.01)
  if reverse or added>.018 or f.brake>.01 or accel< -noise then weight=0 end
  -- Engineering diagnostics only: actual change in heading, distinct
  -- from the steering command. The instrument model never sees these.
  local yaw,drift
  if first.fx and first.fz and f.forwardX and f.forwardZ then
    yaw=(math.atan2 or math.atan)(first.fx*f.forwardZ-first.fz*f.forwardX,
      first.fx*f.forwardX+first.fz*f.forwardZ)/dt
  end
  if first.offset and f.offset then drift=(abs(f.offset)-abs(first.offset))/dt end
  local axles=Axle.observe(t,f,a,yaw,accel,reverse)
  if axles.ready then
    weight=weight*axles.room
    t.sensed=(t.sensed or 0)+1
    if axles.front>.45 then t.push=(t.push or 0)+1 end
    if axles.rear>.35 then t.rotation=(t.rotation or 0)+1 end
  end
  t.feedback={span=dt,axles=axles,time=f.time,gear=f.gear,steer=f.steer,accel=accel,unwind=open,yaw=yaw,drift=drift,
    released=pressure-f.brake,weight=unit(weight),mean=mean}
end

-- S engineering only. Existing path, slip and assist guards can veto an
-- experiment; none of them updates the instrument learner.
local function opportunity(d,c,gas,base,reserve)
  local t=d.trials
  if not t or t.paused or t.disabled or not (t.ready or t.early) or not d.corner then return 0,'inactive' end
  local f=t.feedback
  if not f or d.time<f.time or d.time-f.time>.15 or c.gear~=f.gear
      or f.steer*d.steer<0 or abs(d.steer)>abs(f.steer)+.015 then return 0,'stale' end
  if gas<.99 or gas<=base or d.rawBrake>0 or (d.brake or 0)>.01
    or (d.release or 0)>0 or (c.actualBrake or 0)>.01 then return 0,'proposal' end
  if c.assisted or c.disconnected or c.override or c.pit or c.out~=0 or d.shift or d.locked
    or d.shiftFault or d.dirty or d.mixed or d.changed or d.recovery or d.gap or d.resumeTime
    or d.merging or d.committed or d.finishing or d.stopAfter or d.urgent or d.wheelShock
    or (d.gapTime or 0)>0 or d.previewScale<1 or reserve<=0 then return 0,'transition' end
  if (c.spin or 0)>.06 or (d.slip or 0)>=1 or abs(d.beta or 0)>.035
    or abs(d.error or 0)>.85 or (d.diverging or 0)>.4 then return 0,'stability' end
  if not c.actualGas or c.actualGas<.02 or abs(c.actualGas-d.gas)>.16 then return 0,'feedback' end
  if f.drift and f.drift>.5 and abs(d.error or 0)>.5 then return 0,'diverging' end
  if f.weight<=0 then return 0,'response' end
  return (gas-base)*f.weight*unit(reserve/max(1,d.thrust)),nil
end

function M.apply(d,c,gas,base,reserve,z)
  local room,why=opportunity(d,c,gas,base,reserve)
  d.exitRoom,d.baseGas=room,base
  if not z or z.kind~='exit' or not d.trials or not d.trials.ready then return base end
  if z.gear~=c.gear or z.x<0 or z.x>z.speed*1.25 then return base end
  if room<=0 then z.denied=why return base end
  -- Use the observed response on each tick, not a saved pedal position.
  local phase=z.x/(z.speed*1.25)
  local change=room*unit(z.step)*math.sin(math.pi*phase)
  if change<.0001 then return base end
  z.used=true
  d.pedalTrial=d.probe==z
  d.gasTest=d.pedalTrial and 'exit' or 'exit-reuse'
  return min(gas,base+change)
end

return M
