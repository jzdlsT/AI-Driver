-- Repeated small effects within one session only. This is a conservative
-- replication rule, not a significance test or a persistent training label.
local M={}
local max,abs=math.max,math.abs
function M.check(h,z,r)
  local p=h.small
  h.small=nil
  if (z.kind~='exit' and z.kind~='carry') or r.decision~='unresolved'
      or not z.effect or not z.effect.applied or not r.gain then return end
  local a,c,b=r.attempts[1],r.attempts[2],r.attempts[3]
  local e=c.entry
  local advantage=max(0,e.speed-(a.entry.speed+b.entry.speed)*.5)
  local net=r.gain-advantage*c.seconds/max(1,e.speed)
  local noise=max(.003,abs(a.seconds-b.seconds))
  if net<=noise or abs(e.offset-(a.entry.offset+b.entry.offset)*.5)>.12
      or abs(e.heading-(a.entry.heading+b.entry.heading)*.5)>.012 then return end
  if p and (p.untilTime>=a.entry.time or p.step~=z.step or p.gear~=e.gear
      or abs(p.v-e.speed)>.55 or abs(p.at-z.at)>4 or abs(p.start-c.start)>5
      or abs(p.span-c.span)>8) then return end
  p=p or {n=0,mean=0,m2=0,noise=0,gear=e.gear,v=e.speed,at=z.at,
    step=z.step,start=c.start,span=c.span}
  p.n=p.n+1
  p.untilTime=b.exit.time
  p.noise=max(p.noise,noise)
  local delta=net-p.mean
  p.mean=p.mean+delta/p.n
  p.m2=p.m2+delta*(net-p.mean)
  r.count,r.net=p.n,net
  if p.n<3 then
    h.small=p
    r.decision,r.reason='recheck','small-repeat'
  elseif p.mean>p.noise+2*math.sqrt(max(0,p.m2)/(p.n-1)) then
    r.decision,r.reason='confirmed','small-consistent'
  else r.reason='small-scatter' end
end
return M
