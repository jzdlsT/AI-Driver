-- Hotlap starts timing at a forward crossing without incrementing lapCount.
-- Practice, restarts and ordinary lap increments retain AC's counter gate.
local L={}
function L.start(d,c,count,dt,length,clockSpan)
  if not d.awaitStart then return false end
  -- Position continuity is checked by the driver, independently of
  -- experiment eligibility. A validated gap can straddle the start beam.
  local verified=d.verifiedClock and not d.changed and not d.shiftFault
  if count~=d.lap or d.lastCross or d.dirty or d.recovery or d.pit or (d.mixed and not verified)
      or d.finishing or d.gap or c.override or c.pit or d.discontinuity then
    d.awaitStart=nil
    return false
  end
  local prev=d.startSpline
  d.startSpline=c.s
  if not prev or prev<.95 or c.s>.05 or dt<=0 then return false end
  if verified then dt=math.max(dt,clockSpan or 0) end
  if dt>(verified and .85 or .20) then return false end
  local step=(1-prev+c.s)*length
  if c.v<=0 or (c.forward or 0)<=0 or step<=0 or step>c.v*dt*1.6+2 then return false end
  d.awaitStart=nil
  d.firstLine=d.progress-c.s*length
  return true
end

function L.finish(d,count,length)
  local nextLap=count==d.lap+1
  local covered=d.progress-(d.lastCross or d.firstLine or 0)
  local full=nextLap and covered>=length*.975 and covered<length*1.025
  local first=d.firstLine~=nil and full
  local attempt=nextLap and (d.lastCross~=nil or first)
  d.firstLine,d.awaitStart=nil,nil
  return covered,attempt,attempt and full
end
-- Only the simulator decides legality. Completeness belongs to our clock,
-- and an intervention can invalidate an experiment without losing the time.
function L.verdict(complete,legal,ms,driven,dirty)
  local timed=complete and legal==true and ms>0 and driven==true
  return timed,timed and not dirty
end
return L
