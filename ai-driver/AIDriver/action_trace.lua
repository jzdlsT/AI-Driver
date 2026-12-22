-- One-way engineering diagnostics. Nothing here feeds the pilot or learner.
local R=require('./response')
local T={}
local function num(x) return x and ('%.3f'):format(x) or 'NA' end
function T.new(storage,session)
  local fields={serial=0}
  for i=1,32 do fields['clip'..i]='' end
  local ok,store=pcall(storage,fields,'driver045:trace:')
  return {id=session or 0,store=ok and store or nil,pre={},serial=ok and store and store.serial or 0}
end
function T.flush(t,log)
  if not t or not t.clip then return end
  local rows=table.concat(t.clip,'\n')
  local stored=t.store and pcall(function()
    t.store['clip'..(1+(t.serial-1)%32)]=rows
    t.store.serial=t.serial
  end)
  log(('trace saved session=%d clip=%d rows=%d local=%s'):format(t.id,t.serial,#t.clip-1,tostring(stored==true)))
  t.clip=nil
end
local function frame(d,c,input)
  return ('F %.3f %.6f %.1f %d %.0f %.3f %.3f %.3f %.3f %.3f %.3f %.3f %.3f %.2f %.2f %.4f %.3f %.3f %.3f %s %s %s'):format(
    d.time,c.s,c.v*3.6,c.gear,c.rpm or 0,input.gas,c.actualGas,input.brake,c.actualBrake,
    input.steer,d.error,d.slip,d.lat or 0,d.preview or 0,d.reserve or 0,d.horizonTurn or 0,
    d.utilization or 0,d.rawGas or 0,d.rawBrake or 0,d.limit or '-',d.filter or '-',d.shift and d.shift.target or '-')
end
function T.step(t,d,c,input,log)
  if not t then return end
  if d.finishing or d.recovery or d.resetWait or c.override or
    (t.at and (d.time-t.at>.22 or d.time<=t.at)) then
    T.flush(t,log)
    t.pre,t.at,t.arm,t.shift={},nil,nil,nil
    return
  end
  local shift=d.shift
  if shift and t.shift~=shift then
    local cfg=d.t.vehicle
    local delta,sd,bend,noise=R.contrast(d.t.dash.model,math.floor(c.v*3.6+.5),c.gear,shift.target,input.steer,cfg.thrust)
    log(('gear t=%.3f lap=%d s=%.5f from=%d to=%d kmh=%.1f rpm=%.0f gas=%.3f brake=%.3f nextDriveDelta=%s spread=%s bendDelta=%s bendSpread=%s preview=%.1f'):format(
      d.time,d.lap,c.s,c.gear,shift.target,c.v*3.6,c.rpm or 0,input.gas,input.brake,
      num(delta),num(sd),num(bend),num(noise),d.preview or 0))
  end
  t.shift=shift
  -- Trigger at controller frequency, including a one-frame suppression.
  if input.gas>=.985 then t.arm=true end
  local onset=t.arm and (input.gas<.965 or d.filter=='weak' or (d.rawGas or 1)<.94)
  if onset then t.arm=nil end
  if not onset and t.at and d.time-t.at<.05-1e-6 then return end
  local row=frame(d,c,input)
  t.at=d.time
  if onset and not t.clip then
    t.serial=t.serial+1
    local _,_,loss,noise=R.contrast(d.t.dash.model,math.floor(c.v*3.6+.5),c.gear,c.gear,input.steer,d.t.vehicle.thrust)
    local title=('lift session=%d clip=%d lap=%d t=%.3f s=%.6f kmh=%.1f gear=%d reason=%s filter=%s bendDelta=%s bendSpread=%s'):format(
      t.id,t.serial,d.lap,d.time,c.s,c.v*3.6,c.gear,d.limit or '-',d.filter or '-',num(loss),num(noise))
    log(title)
    t.clip={title}
    for _,r in ipairs(t.pre) do t.clip[#t.clip+1]=r end
    t.untilTime=d.time+.65
  end
  if t.clip then
    t.clip[#t.clip+1]=row
    if d.time>=t.untilTime or #t.clip>=28 then T.flush(t,log) end
  end
  t.pre[#t.pre+1]=row
  if #t.pre>6 then table.remove(t.pre,1) end
end
return T
