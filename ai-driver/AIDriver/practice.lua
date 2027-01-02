-- Session-only exploration for solo practice. Compare local load estimates,
-- pedal changes and line changes without a lap-wide pace parameter.
local P={}
local Adaptive=require('./adaptive')
local Course=require('./course')
local Groups=require('./group_search')
local Lift=require('./lift_test')
local Line=require('./line_search')
local Search=require('./pedal_search')
local floor,abs,max,min=math.floor,math.abs,math.max,math.min
function P.new(length,log,course,book)
  -- Legacy fixtures with no geometry retain their original coordinates.
  local grid=course and Course.build(course)
  local n=grid and grid.n or max(8,floor(length/55+.5))
  local m={n=n,width=length/n,log=log,grid=grid,book=book,paths=grid and {} or nil,cells={},rows={},searching=true,quiet=0}
  for i=0,n-1 do m.cells[i]={base=1,value=1,visits=0} end
  return m
end

-- Only for a short, continuous loss of frame timing. Never write ready:
-- observations on either side of a gap cannot become one scored attempt.
function P.restore(t,d,c,dt,alignment,span)
  if not t or not t.restoreAge then return end
  if t.disabled or t.cooldown or t.ready or d.recovery or d.finishing or d.stopAfter
    or d.changed or d.dirty or d.discontinuity or d.pit or d.shiftFault
    or c.out~=0 or c.override or c.pit or c.unstable or c.v<5 or (c.forward or 0)<0
    or span>.85 or dt<=0 or (d.gap and not d.gap.verified)
    or (d.mixed and not d.verifiedClock) then
    t.restoreAge,t.restore=nil,nil
    return
  end
  -- A temporary line deviation need not erase the entire recovery
  -- latch. Only an on-road, feasible and settled path may carry a prior.
  local localPath=d.merging and d.replanned and (d.diverging or 0)<.65
    and abs(d.pathError or d.error)<1.5 and (d.slip or 0)<1.03
  if t.paused or d.gap or span>.12 or alignment<.94
    or ((d.merging or abs(d.error)>1.5) and not localPath)
    or d.locked or abs(d.beta or 0)>.04 or (d.slip or 0)>1.1 then
    t.restoreAge,t.restore=0,nil
    return
  end
  t.restoreAge=t.restoreAge+dt
  local amount=min(1,(t.restoreAge-.30)/.45)
  if amount>0 then
    if not t.restore then t.log('practice restored=accepted-only scoring=off') end
    t.restore=amount
  end
end

-- Interpolate around the lap seam, also for the braking preview ahead.
function P.factor(m,s,reference)
  if not m then return 1 end
  local x=Course.x(m,s)-.5
  local i=floor(x)
  local a,b=m.cells[i%m.n],m.cells[(i+1)%m.n]
  if reference then return a.base+(b.base-a.base)*(x-i) end
  return a.value+(b.value-a.value)*(x-i)
end

-- Record only binding changes in the controller relative to a preview
-- computed on this same frame with pending proposals removed.
function P.touch(m,s)
  local x=Course.x(m,s)-.5
  local i=floor(x)
  for j=i,i+1 do
    local c=m.cells[j%m.n]
    if c.pending and (1-abs(x-j))*(c.value-c.base)>.001 then c.used=true end
  end
end

function P.sample(m,f)
  if not m or not m.searching then return end
  local i=floor(Course.x(m,f.distance))%m.n
  if f.speed<5 then m.last=nil return end
  -- The sample immediately after wrapping can precede the official lap
  -- callback. Never append it to the start of the just-completed lap.
  if m.index and i<m.index then return end
  m.index=i
  local a=m.rows[i] or {n=0,g=0,b=0,gas=0,brake=0,need=0,steer=0}
  m.rows[i]=a
  local e=m.grid and m.grid.edge
  local width=e and e[i+1]-e[i] or m.width
  local position=f.distance-(e and e[i] or i*m.width)
  if not a.start and position<.25*width then a.start=f.time-position/f.speed end
  if position>.75*width then a.finish=f.time+(width-position)/f.speed end
  if e then Groups.observe(m,a,f) end
  Line.sample(a,f)
  Lift.sample(a,f,m.lift and m.lift.i==i and position/width)
  Search.observe(a,f)
  if f.interrupted or not f.observedGas or not f.observedBrake then
    if e then a.run,a.since,a.suffix,a.blocked=nil,nil,0,true end
    m.last=nil
    return
  end
  -- Strong, settled deceleration is evidence that a driver can correct
  -- an optimistic entry. It is not a lateral grip measurement.
  local p=m.last
  if p and f.time>p.time and f.time-p.time<.16 and f.observedBrake>.45 and p.brake>.45 then
    local dec=(p.speed-f.speed)/(f.time-p.time)
    if dec>0 and dec<40 then
      m.decel=m.decel or {}
      m.decel[#m.decel+1]=dec
    end
  end
  m.last={time=f.time,speed=f.speed,brake=f.observedBrake}
  if e then Course.observe(a,f) end
  a.n=a.n+1
  a.g,a.b=a.g+f.observedGas,a.b+f.observedBrake
  a.gas,a.brake=a.gas+f.gas,a.brake+f.brake
  a.steer=a.steer+abs(f.steer)
  if f.filter=='combined' or abs(f.steer)>.025 or f.brake>.03 then
    a.need=a.need+max(f.brake,1-f.gas)
  end
end

local function reset(c)
  c.value,c.ref,c.pending,c.tries=c.base,nil,false,0
  c.used,c.wait,c.confirm=nil,nil,nil
end
function P.abort(m)
  if not m then return end
  Line.cancel(m)
  Lift.cancel(m)
  m.rows,m.tail,m.last,m.decel,m.index={},nil,nil,nil,nil
  for _,c in pairs(m.cells) do
    c.probe=nil
    if c.pending then reset(c) end
  end
end

-- Charge only the nearby approach and overlapping interpolants. Keep the
-- last repeatable estimate elsewhere. The independent recovery guard handles
-- failures even at the original prior.
function P.fail(m,s,approaches)
  if not m then return end
  local i=floor(Course.x(m,s))
  local reach=2
  for _,a in ipairs(approaches or {}) do
    if math.abs(a.at-s)<1 then reach=max(reach,Course.back(m,i,a.reach)+1) end
  end
  for j=-reach,1 do
    Line.cancel(m,(i+j)%m.n)
    Lift.cancel(m,(i+j)%m.n)
    local c=m.cells[(i+j)%m.n]
    if c.value>1 and not c.hold then
      if m.adaptive then Adaptive.incident(m,c) end
      c.bad=min(c.bad or c.value,c.value)
      if not c.pending then c.base=c.previous or 1 end
      if c.base>=c.bad then c.base=1 end
      c.previous=nil
    end
    reset(c)
    c.probe,c.learned,c.step=nil,nil,nil
    c.defer,c.unseen=nil,nil
    if approaches then
      -- A failed entry can involve older, accepted gains upstream as well.
      -- Require repeatable passes before probing that approach again.
      c.strikes=(c.strikes or 0)+1
      c.base=1+(c.base-1)*.5
      c.value,c.watch=c.base,1+c.strikes
    end
    c.hold=true
  end
  m.log(('practice fault=%.1f cell=%d'):format(s,i))
end

-- Score the approach and following road together. The last two cells
-- wait for a real continuation after the stripe, never a fabricated wrap.
local function window(rows,i,n,nextRows)
  local r={seconds=0,g=0,b=0,gas=0,brake=0}
  for j=i,i+2 do
    local a
    if j<n then a=rows[j] elseif nextRows then a=nextRows[j-n] end
    if not a or a.n<3 or not a.start or not a.finish or a.finish<=a.start then return end
    r.seconds=r.seconds+a.finish-a.start
    for _,k in ipairs({'g','b','gas','brake'}) do r[k]=r[k]+a[k]/a.n/3 end
    if j==i then
      r.entry,r.bins=a.first,a.bins
      r.need,r.steer=a.need/a.n,a.steer/a.n
      r.vIn,r.press,r.lifts,r.coasts=a.vIn,a.press or 0,a.lifts or 0,a.coasts or 0
      r.localGas,r.localBrake,r.actualGas,r.actualBrake=a.gas/a.n,a.brake/a.n,a.g/a.n,a.b/a.n
    end
    r.vOut=a.vOut
  end
  return r
end

local function propose(m,c,r,support)
  if not m.adaptive and r.need<.035 then return false end
  -- More headroom when repeatedly lifting with little wheel angle.
  -- Information and a known failed attempt both shrink the next step.
  local step=support*(.08+.17*math.sqrt(r.need))/(1+2*r.steer+math.sqrt(c.visits)*.34)
  if m.adaptive then
    step=Adaptive.step(m,c,r,step)
    if not step then return false end
  else
    if c.bad then step=min(step,(c.bad-c.base)*.5) end
    if step<.01 then return false end
  end
  c.value,c.ref,c.pending,c.tries,c.confirm=c.base+step,r,true,0,nil
  c.used,c.boundRetry=false,nil
  return true
end

-- A gap stops all unverified actions immediately. Preserve both sides
-- of an existing comparison, not just the lap with the intervention.
function P.prefix(m,rescue)
  if not m or not m.searching or not m.index then return end
  local stop=m.index-(rescue and Course.back(m,m.index,600) or 1)
  local rows={trials={},rescue=rescue}
  if not rescue then
    rows.route,rows.lift=m.route,m.lift
    m.route,m.lift=nil,nil
  end
  for i=0,m.n-1 do
    local a,c=m.rows[i],m.cells[i]
    if i<=stop and a and not a.badLine and not c.hold and not c.watch then
      rows[i]=a
    end
    if c.pending or c.probe then
      rows.trials[i]={base=c.base,value=c.value,ref=c.ref,used=c.used,tries=c.tries,
        pending=c.pending,probe=c.probe,wait=c.wait,confirm=c.confirm}
    end
  end
  return rows
end

function P.resume(m,rows,remaining)
  if not rows or not m.searching then return end
  local scored,retry=0,0
  m.rows=rows
  m.route,m.lift=rows.route,rows.lift
  for i,r in pairs(rows.trials) do
    local c=m.cells[i]
    local full=i<m.n-2 and window(rows,i,m.n,nil)
    if not c.watch and not c.hold and r.base==c.base and not rows.rescue then
      -- Incomplete trials retry from the ORIGINAL reference. No stale
      -- actuator evidence can carry across the break or the lap seam.
      if i<m.n-2 and (r.pending and r.ref or r.probe) then
        c.value,c.ref,c.pending,c.tries=r.value,r.ref,r.pending,r.tries
        c.used,c.probe=full and r.used or false,r.probe
        c.confirm=r.confirm
        if c.probe and not full then c.probe.used=nil end
        if full then scored=scored+1 else retry=retry+1 end
      end
    elseif rows.rescue then
      -- A rescued pass may suggest a clean reference upstream. Never
      -- relabel an interrupted action as that reference.
      rows[i]=nil
    end
  end
  rows.trials,rows.route,rows.lift=nil,nil,nil
  m.log(('practice closed comparisons=%d retries=%d'):format(scored,retry))
  P.cross(m,remaining,true)
end

function P.cross(m,remaining,partial)
  if m.decel and #m.decel>=6 then
    table.sort(m.decel)
    local high=m.decel[math.ceil(.85*#m.decel)]
    m.support=high^4/(high^4+9.81^4)
  end
  m.decel,m.last,m.index=nil,nil,nil
  m.pass=(m.pass or 0)+1
  local priorIndex,priorPass
  local lastPedal=-3
  local accepted={}
  local asked,observed,better,blocked,nextCount,binding=0,0,0,0,0,0
  local idle,flat,unmatched,deferred=0,0,0,0
  local locked,seconds=0,0
  for i=0,m.n-1 do
    local c=m.cells[i]
    c.fresh=nil
    local seam=i>=m.n-2
    local r
    if seam then
      if m.tail then r=window(m.tail,i,m.n,m.rows) end
    else r=window(m.rows,i,m.n,nil) end
    if partial and not r then
      -- The missing window has no vote, including on strike cooldown.
    elseif Line.locked(m,i) or Lift.locked(m,i) then
      -- Count only covered time held constant by a line comparison.
      local a=m.rows[i]
      if Line.locked(m,i) and a and a.start and a.finish and a.finish>a.start then
        locked,seconds=locked+1,seconds+a.finish-a.start
      end
    elseif c.watch then
      if r then
        c.watch=c.watch-1
        if c.watch<=0 then c.watch=nil end
      end
      c.hold=nil
    elseif c.probe then
      Search.score(m,c,r,i)
    elseif c.hold then
      c.hold=nil
      m.rows[i]=nil
    elseif seam and c.wait then
      c.wait=nil
    elseif r then
      r.pass=m.pass
      local retry=false
      if c.pending then
        asked=asked+1
        if c.used then binding=binding+1 end
        local old=c.ref
        local dg,db=r.gas-old.gas,r.brake-old.brake
        local acted=c.used and ((abs(dg)>.008 and dg*(r.g-old.g)>0 and abs(r.g-old.g)>.006)
          or (abs(db)>.006 and db*(r.b-old.b)>0 and abs(r.b-old.b)>.004))
        local gain=(old.seconds-r.seconds)/old.seconds
        if c.used then c.unseen=nil end
        if acted then
          observed=observed+1
          c.defer,c.unseen=nil,nil
        else
          blocked=blocked+1
          if not c.used then idle=idle+1
          elseif abs(dg)<=.008 and abs(db)<=.006 then flat=flat+1
          else unmatched=unmatched+1 end
        end
        local verdict,shared
        if m.adaptive then
          local together=not partial and not seam and not c.confirm and not c.danger
            and priorIndex==i-1 and old.pass and priorPass==old.pass and old.pass==m.pass-1
          verdict,shared=Adaptive.evaluate(m,c,old,r,acted,gain,dg,db,together)
        end
        local win=acted and (m.adaptive and verdict=='win' or not m.adaptive and gain>.003)
        if verdict=='rebase' then
          reset(c)
          c.stalled,retry=true,true
        elseif m.grid and win and (m.support or .5)<.32 and not c.confirm then
          -- Less authority to correct an entry: require a second clean gain.
          c.confirm,c.used,c.wait,c.tries=true,false,seam,1
          retry=true
        elseif win then
          if m.adaptive then
            c.soft=nil
            Adaptive.accept(m,shared)
            if not c.danger and not c.confirm then priorIndex,priorPass=i,old.pass end
          end
          c.fresh=true
          c.previous,c.base=c.base,c.value
          c.visits,c.stalled=c.visits+1,false
          better=better+1
          accepted[better]=tostring(i)
          reset(c)
        elseif acted and gain<-.008 or c.tries>=1 then
          if acted and not m.adaptive then c.bad=min(c.bad or c.value,c.value)
          elseif m.grid and not c.confirm and not c.used and not c.boundRetry then
            -- A failed actuator check is not a finding about available
            -- grip. Give pedal trials a turn, then retry from a fresh pass.
            c.unseen=min(5,(c.unseen or 0)+1)
            if c.unseen>=2 then c.defer=c.unseen-1 end
          end
          reset(c)
          c.stalled=true
          retry=true -- collect the next reference back at baseline
        else
          c.boundRetry=c.used
          c.tries,c.used=c.tries+1,false
          c.wait=seam
          retry=true
        end
      end
      -- Wrapped windows need two crossings. Use the existing load trial
      -- there and never attribute an incomplete pedal observation.
      -- Extra pressure trials displace load learning, even when the
      -- actuator cannot apply them. Leave normal braking feedback intact.
      if not retry and not seam and i-lastPedal>=3 and r.press<3 and Search.offer(c,r,m.support or .5) then
        lastPedal=i
        c.stalled=false
      elseif not retry then
        -- When other windows are improving, the approach is still
        -- changing. Re-measure now rather than skipping a new entry.
        if not m.adaptive and m.quiet==0 then c.defer,c.unseen=nil,nil end
        if c.defer and c.defer>0 then
          c.defer=c.defer-1
          deferred=deferred+1
        elseif propose(m,c,r,m.support or .5) then c.wait=seam end
      end
    elseif c.pending then
      reset(c)
    end
    if c.pending or c.probe then nextCount=nextCount+1 end
  end
  if not (m.grid and m.grid.track.fixedLine) then Line.cross(m,remaining,partial) end
  Lift.cross(m,remaining,partial,window)
  if m.route or m.lift then
    nextCount=0
    for _,c in pairs(m.cells) do if c.pending or c.probe then nextCount=nextCount+1 end end
  end
  m.tail,m.rows=m.rows,{}
  if partial then m.tail=nil end
  if not partial then m.quiet=(better==0 and (asked>0 or nextCount==0)) and m.quiet+1 or 0 end
  -- Do not terminate a fixed-line study while a deferred local retest is due.
  if m.adaptive and not partial and m.grid and m.grid.track.fixedLine then
    for _,c in pairs(m.cells) do
      if (c.defer or 0)>0 or c.soft or (c.watch or 0)>0 then m.quiet=0 break end
    end
  end
  if not partial and not m.route and not m.lift and (not m.grid or m.grid.track.fixedLine or m.groups and not m.survey and m.round>=7) and (m.quiet>=3 or nextCount==0 and m.quiet>=2) then
    P.abort(m)
    m.searching=false
    nextCount=0
  end
  if m.grid then
    m.log(('detail idle=%d flat=%d mismatch=%d deferred=%d locked=%d lockSec=%.3f'):format(
      idle,flat,unmatched,deferred,locked,seconds))
  end
  m.log(('practice asked=%d observed=%d faster=%d blocked=%d pending=%d binding=%d support=%.2f accepted=%s'):format(
    asked,observed,better,blocked,nextCount,binding,m.support or .5,better>0 and table.concat(accepted,',') or '-'))
end
return P
