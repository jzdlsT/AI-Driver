-- Session-local, bounded one-dimensional direct search. The argument is a
-- planning multiplier, not an estimate of tyre mu. No track or game access.
local P={}
local min,max,abs=math.min,math.max,math.abs
-- Keep a recovery floor. Only observed results bracket the search above.
local floor=.78

-- A/B single-car training. This seed is a prior, never the tyre limit.
-- Keep the more conservative of two recent compatible observations.
-- The latest trial on its own cannot raise the next start.
function P.initial(m,temp,grip,wet)
  if wet~=false or not temp or not grip or grip<.95 then return .92,'fallback' end
  local recent
  for i=#m.laps,1,-1 do
    local r=m.laps[i]
    if abs(r.temp-temp)<=6 and abs(r.grip-grip)<=.02 then
      if recent then
        if recent.ms<=r.ms*1.01 and abs(recent.pace-r.pace)<=.075 then
          return min(recent.pace,r.pace),'supported'
        end
        -- An unexplained drop or discontinuity cannot promote an old high.
        return min(1,recent.pace,r.pace),'recheck'
      end
      recent=r
    end
  end
  return min(1,recent and recent.pace or 1),'cold'
end
function P.new(initial,radius)
  return {initial=initial,radius=radius or .06,noise=0}
end

-- Accumulate duration and severity, not just a tyre or tracking peak.
-- No inference of understeer / oversteer from aggregate wheel slip.
function P.observe(s,slip,error,dt)
  local load=max(0,slip-1)^2+max(0,abs(error)/2-1)^2
  s.exposure=(s.exposure or 0)+load*dt
end

-- Call exactly once per complete attempt. Only an accepted result can move
-- the incumbent. Return to it after failure before trying a smaller change.
function P.update(s,x,o)
  local exposure=s.exposure or 0
  s.exposure=0
  if o.skip then s.repeatMs=nil return s.best or s.initial,'excluded' end
  if not o.valid then
    s.repeatMs=nil
    if s.best and x>s.best then
      s.upper=min(x,s.upper or x)
      return s.best,'backoff'
    end
    -- No usable reference, or the reference itself is no longer reliable.
    s.upper=min(x,s.upper or x)
    s.best,s.ms=nil,nil
    -- Consecutive failures must still reach the feasible region. Halving
    -- the retreat repeatedly could leave even the first reference unsafe.
    s.retreat=(s.retreat or s.radius*.5)*1.5
    s.initial=max(floor,x-s.retreat)
    return s.initial,'rebase'
  end
  local ms=o.ms
  if not ms or ms<1000 or ms>3600000 or ms~=ms then s.repeatMs=nil return s.best or s.initial,'no-time' end
  if not s.best then
    s.best,s.ms,s.retreat,s.load=x,ms,nil,exposure
  elseif x==s.best then
    s.noise=.7*s.noise+.3*abs(ms-s.ms)
    s.ms=.5*(s.ms+ms)
    s.load=.5*(s.load+exposure)
  else
    -- Repeat a candidate before crediting a gain or rejecting a noisy lap.
    if not s.repeatMs then s.repeatMs,s.repeatLoad=ms,exposure return x,'repeat' end
    local mean=(ms+s.repeatMs)*.5
    local uncertainty=max(1,s.noise,abs(ms-s.repeatMs)*.5)
    s.repeatMs=nil
    if mean+uncertainty>=s.ms then
      s.upper=min(s.upper or x,x)
      return s.best,'no-gain'
    end
    -- Compare seconds gained with the added exposure (time integral).
    -- A steep increase in cost contracts the trust region even on success.
    exposure=(exposure+s.repeatLoad)*.5
    local gain=(s.ms-mean)*.001
    local extra=max(0,exposure-s.load)
    s.scale=gain/(gain+extra)
    s.best,s.ms,s.load=x,mean,exposure
    s.noise=uncertainty*.5
  end
  -- Once bracketed, refine the interval. A failed trial never forces a
  -- permanently coarse grid. Stop below meaningful numerical resolution.
  if s.upper then
    if s.upper-s.best<.0002 then return s.best,'resolved' end
    return (s.best+s.upper)*.5,'refine'
  end
  -- A brief slide can still produce a repeatable gain. Sustained stress
  -- reduces exploratory distance but does not discard a valid time.
  local nextX=s.best+s.radius*(s.scale or 1)/math.sqrt(1+exposure)
  if nextX-s.best<.0001 then return s.best,'hold' end
  return nextX,'probe'
end
return P
