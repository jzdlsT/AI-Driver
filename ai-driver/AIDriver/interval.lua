-- Offline engineering evaluator. No SDK calls, pedal decisions or memory writes.
-- One trace per attempted pass. Distance in metres (wrapped), time in seconds
-- on one monotonic clock. "context" identifies session, setup, conditions,
-- reference policy, fixed line and experiment. Only "action" may change.
local E = {}
local abs, max = math.abs, math.max
local function finite(x) return type(x)=='number' and abs(x)<math.huge end
local function name(x) return type(x)=='string' and #x>0 end

local function checkFrame(f, length)
  if type(f)~='table' then return 'missing' end
  if f.status~='ok' then return name(f.status) and f.status or 'unknown' end
  for _,k in ipairs({'time','distance','speed','offset','heading','gear'}) do
    if not finite(f[k]) then return 'missing' end
  end
  if f.distance<0 or f.distance>=length or f.speed<0 or f.gear<0 or f.gear%1~=0 then
    return 'invalid'
  end
end

-- Heading is a signed angle to the route in radians, not a world yaw.
local function crossing(a,b,f)
  local function lerp(k) return a[k]+(b[k]-a[k])*f end
  return {time=lerp('time'),speed=lerp('speed'),offset=lerp('offset'),
    heading=lerp('heading'),gear=f==0 and a.gear or f==1 and b.gear
      or a.gear==b.gear and a.gear or 0}
end

function E.measure(zone, pass)
  local L,start,span=zone.length,zone.start,zone.span
  assert(finite(L) and finite(start) and finite(span) and start>=0 and start<L
    and span>0 and span<L and finite(zone.maxGap) and zone.maxGap>0
    and finite(zone.maxRate) and zone.maxRate>0 and zone.maxGap*zone.maxRate<L/2)
  local out={context=pass.context,action=pass.action,start=start,span=span,length=L,
    maxGap=zone.maxGap,maxRate=zone.maxRate}
  if finite(pass.lossSeconds) and pass.lossSeconds>=0 then out.lossSeconds=pass.lossSeconds end
  local function stop(reason)
    out.reason=reason
    return out
  end
  if not name(pass.context) or not name(pass.action) then return stop('identity') end
  -- Outcome supplied separately so even a rescue with no final frame is kept.
  if pass.outcome~='ok' then return stop(name(pass.outcome) and pass.outcome or 'unknown') end
  local frames=pass.frames
  if type(frames)~="table" or #frames<2 then return stop('incomplete') end
  local prev=frames[1]
  local err=checkFrame(prev,L)
  if err then return stop(err) end
  local position=-((start-prev.distance)%L)
  for i=2,#frames do
    local cur=frames[i]
    err=checkFrame(cur,L)
    if err then return stop(err) end
    local dt=cur.time-prev.time
    if dt<=0 or dt>zone.maxGap then return stop('clock-gap') end
    local ds=(cur.distance-prev.distance+L/2)%L-L/2
    if ds<0 or ds>dt*zone.maxRate then return stop('discontinuity') end
    if ds>0 and not out.entry and position<=0 and position+ds>=0 then
      out.entry=crossing(prev,cur,-position/ds)
    end
    if out.entry and ds>0 and position+ds>=span then
      out.exit=crossing(prev,cur,(span-position)/ds)
      out.seconds=out.exit.time-out.entry.time
      return out
    end
    position,prev=position+ds,cur
  end
  return stop('incomplete')
end

local function comparable(a,b,tol)
  return a.gear>0 and a.gear==b.gear and abs(a.speed-b.speed)<=tol.speed
    and abs(a.offset-b.offset)<=tol.offset and abs(a.heading-b.heading)<=tol.heading
end

function E.compare(a,c,b,tol)
  for _,k in ipairs({'speed','offset','heading','drift','resolution'}) do
    assert(finite(tol[k]) and tol[k]>=0,k)
  end
  local r={decision='unknown',attempts={a,c,b}}
  local function reject(reason)
    r.reason=reason
    return r
  end
  if c.reason then
    if c.reason=='spin' or c.reason=='rescue' or c.reason=='invalid-lap' then
      r.decision='failed'
    end
    return reject(c.reason)
  end
  if a.reason or b.reason then return reject('reference-incomplete') end
  for _,key in ipairs({'context','start','span','length','maxGap','maxRate'}) do
    if a[key]~=c[key] or a[key]~=b[key] then return reject('mismatch') end
  end
  if a.action~=b.action or a.action==c.action then return reject('actions') end
  if a.exit.time>=c.entry.time or c.exit.time>=b.entry.time then return reject('order') end
  for _,side in ipairs({'entry','exit'}) do
    if not (comparable(a[side],b[side],tol) and comparable(a[side],c[side],tol)
        and comparable(c[side],b[side],tol)) then
      return reject(side=='exit' and 'extend-window' or 'entry')
    end
  end
  local drift=abs(a.seconds-b.seconds)
  if drift>tol.drift then return reject('drift') end
  local w=(c.entry.time-a.entry.time)/(b.entry.time-a.entry.time)
  r.reference=a.seconds+(b.seconds-a.seconds)*w
  r.gain=r.reference-c.seconds
  -- Conservative dead band for a single trial, not a confidence interval.
  r.band=max(tol.resolution,drift)
  r.decision=r.gain>r.band and 'retest' or r.gain< -r.band and 'slower' or 'unresolved'
  return r
end
return E
