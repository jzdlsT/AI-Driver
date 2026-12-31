-- S experiments are engineering-only. They cannot populate the instrument
-- model, the pace profile, or a human-input-only driver. No simulator API.
local Practice=require('./practice')
local E=require('./interval')
local Z=require('./trial_zones')
local X=require('./exploration')
local Exit=require('./exit_response')
local C=require('./corner_response')
local R=require('./response')
local Axle=require('./axle_response')
local Repeat=require('./repeatability')
local T={}
local Local=require('./local_policy')
local max,min,abs=math.max,math.min,math.abs
local function limit(x,lo,hi) return max(lo,min(x,hi)) end
local tolerances={speed=1.4,offset=.55,heading=.055,drift=.30,resolution=.035}
local steps={carry=.55,exit=.22,line=.22,rotate=.035,corner=.065,peak=.12,light=.35,joint=.18,build=.22,point=.055,release=.16,gas=.25,up=.025,down=1}
local function log(t,fmt,...) t.log(fmt:format(...)) end

-- A stored hint is only an invitation to repeat a trial, never permission
-- to promote a driver. Do not resume an unfinished bracket in another stint.
function T.new(length,context,logger,store)
  local t={length=length,context=context,log=logger,store=store,round=0,
    history={},rows={},zones={},short=X.new(),faults=0,
    frames=0,usable=0,selected=0,scored=0,pausedSeconds=0,watch=0,lastWindows=0,
    early=false,stage='标定',clock=nil}
  -- Short stints must not always restart with the same experiment.
  -- Carry only the completed schedule index. Wins are session-local.
  if store and type(store.cursor)=='number' and store.cursor>=0 and store.cursor<1000000 then
    t.round=math.floor(store.cursor)
  end
  if store and type(store.hints)=='string' then
    for key,step,visits in store.hints:gmatch('([a-z]+%-%d+%-%d+),([^,;]+),(%d+);') do
      local kind=key:match('^%a+')
      local v=tonumber(step)
      if steps[kind] and v and abs(v)>0 and abs(v)<=steps[kind]*4 then
        t.history[key]={step=v,visits=min(999,tonumber(visits)),wins=0}
      end
    end
  end
  return t
end

local function save(t)
  if not t.store then return end
  t.store.cursor=t.round
  local parts={}
  for key,h in pairs(t.history) do
    parts[#parts+1]=('%s,%.8g,%d;'):format(key,h.step,h.visits)
  end
  table.sort(parts)
  if #parts<=512 then t.store.hints=table.concat(parts) end
end

local function learn(t,z,decision,r)
  local h=t.history[z.key]
  if decision~='recheck' then h.small=nil end
  if decision=='unknown' then h.wins=0 return end
  h.visits=h.visits+1
  if decision=='recheck' then
    h.wins=0
  elseif decision=='retest' or decision=='confirmed' then
    local proposal=z.threshold or z.step
    if h.proposal and abs(h.proposal-proposal)>.0001 then h.wins=0 end
    h.proposal=proposal
    h.wins=h.wins+1
    if h.wins>=2 or decision=='confirmed' then
      -- Probe farther on the next comparison, still versus the original.
      if z.kind=='corner' and t.corner then C.confirm(t.corner,z) end
      if t.corner then
        Local.accept(t.corner,z)
        h.adopted=t.corner.policies[z.key]~=nil
      end
      h.step=h.step*1.25
      h.wins=0
    end
  elseif decision=='failed' or decision=='slower' then
    h.step=r and X.next(h,z,r) or h.step*.5
    h.wins=0
    if z.kind=='up' or z.kind=='line' then h.step=-h.step end
  elseif decision=='unresolved' then
    h.wins=0
    h.step=X.next(h,z,r)
  end
  local scale=steps[z.kind]
  h.step=limit(abs(h.step),scale/32,scale*4)*(h.step<0 and -1 or 1)
  if z.kind=='down' then h.step=1 end
  log(t,'update site=%s decision=%s next=%.5f repeat=%d',z.key,decision,h.step,h.wins)
end

local function result(t,z)
  local r
  for j=1,3 do
    local a,c,b=z.passes[1][j],z.passes[2][j],z.passes[3][j]
    r=E.compare(a,c,b,tolerances)
    if r.reason~='extend-window' then
      Repeat.check(t.history[z.key],z,r)
      if r.count then log(t,'replica site=%s n=%d net=%.5f result=%s',z.key,r.count,r.net,r.decision) end
    end
    log(t,'score round=%d site=%s span=%.1f ref1=%.4f trial=%.4f ref2=%.4f gain=%s decision=%s reason=%s band=%s',
      t.round,z.key,a.span,a.seconds or -1,c.seconds or -1,b.seconds or -1,
      r.gain and ('%.4f'):format(r.gain) or 'NA',r.decision,r.reason or (r.decision=='unresolved' and 'within-noise' or '-'),
      r.band and ('%.4f'):format(r.band) or 'NA')
    if r.reason~='extend-window' then break end
  end
  if z.kind=='exit' then
    log(t,'response site=%s executed=%s evaluation=%s cause=%s',
      z.key,tostring(z.effect and z.effect.applied or false),r.decision,
      z.effect and z.effect.cause or 'no-command')
  end
  t.scored=t.scored+1
  learn(t,z,r.decision,r)
end

-- A requested pedal change alone cannot establish blame for a failure.
local function fault(t,z)
  if z.phase~=2 or not z.used or not z.frames or not z.travel
      or z.travel>z.lead+max(60,z.speed*2) then return end
  X.effect(z)
  if z.effect then X.record(t.short,z,t.history[z.key],t.log) end
  if z.used then learn(t,z,'failed') end
end

local function summary(t,why)
  local m=t.short
  log(t,'axle reason=%s ready=%d front=%d rear=%d releaseRoom=%d trial=%d reused=%d',
    why,t.sensed or 0,t.push or 0,t.rotation or 0,t.roomCount or 0,t.carry or 0,t.carryReuse or 0)
  log(t,'response reason=%s fullLimited=%d eligible=%d trial=%d reused=%d',
    why,t.limited or 0,t.eligible or 0,t.tested or 0,t.reused or 0)
  log(t,'explore reason=%s windows=%d mae=%.3f pedalTrials=%d changed=%d blocked=%d partial=%d',
    why,m.samples,m.error/max(1,m.samples),m.attempts,m.executed,m.blocked,m.partial)
  log(t,'health reason=%s frames=%d usable=%d selected=%d pedalRequests=%d scored=%d pausedSeconds=%.2f state=%s',
    why,t.frames,t.usable,t.selected,m.requests or 0,t.scored,t.pausedSeconds,
    t.stalled and 'stalled' or t.pauseReason or 'active')
end

-- A local guard changes that comparison. Other non-overlapping trials still
-- have to match their own measured entry and exit states.
function T.enablePractice(t,course,book)
  t.practice=Practice.new(t.length,t.log,course,book)
end

function T.invalidate(t,at,approaches)
  Practice.fail(t.practice,at,approaches)
  for _,h in pairs(t.history) do
    if h.small and abs((at-h.small.at+t.length/2)%t.length-t.length/2)<max(100,h.small.span) then
      h.small=nil
    end
  end
  for _,z in ipairs(t.zones) do
    local x=(at-z.start)%t.length
    if z.phase<=3 and (x<z.total+100 or x>t.length-60) then
      local h=t.history[z.key]
      if h then h.small,h.wins=nil,0 end
      if t.active==z then fault(t,z) t.active=nil end
      z.cancelled,z.phase,z.frames,z.baseline=true,4,nil,nil
      log(t,'cancel round=%d site=%s reason=local-guard loss=NA',t.round,z.key)
    end
  end
end

function T.abort(t,why)
  if not t or t.disabled then return end
  if t.pauseReason and (why=='finish' or why=='takeover' or why=='profile') then
    log(t,'pause end reason=%s seconds=%.3f',t.pauseReason,t.pauseAge)
    t.pauseReason,t.paused=nil,false
  end
  for _,h in pairs(t.history) do h.small,h.wins=nil,0 end
  -- A clock gap cancels every open comparison. The controller may later
  -- read accepted experience, independently of the scoring latch.
  t.restoreAge=why=='clock-gap' and t.ready and t.practice and not t.cooldown and 0 or nil
  t.restore=nil
  local severe=why=='rescue' or why=='spin'
  if (severe or why=='clock-gap') and t.ready then
    t.closed=Practice.prefix(t.practice,severe)
  elseif not severe and why~='clock-gap' then t.closed=nil end
  Practice.abort(t.practice)
  for _,z in ipairs(t.zones) do
    -- A fault after a finished window invalidates its comparison without
    -- blaming a distant action for an unrelated mistake.
    if severe and t.active==z then
      fault(t,z)
    end
    log(t,'cancel round=%d site=%s phase=%d touched=%s reason=%s loss=NA',
      t.round,z.key,z.phase,tostring(z.used==true),why)
  end
  -- Preserve hypotheses, never scores or a partial pass as a reference.
  -- Drop the tail where the failure may have started. The next attempt
  -- must collect a complete new reference with a clean entry.
  t.prefix=nil
  if severe and #t.rows>3 then
    local safe=Z.pick(t.rows,t.length,t.round+1,t.history,true,
      function(z) return not C.blocked(t.corner,z) end)
    if #safe>0 then
      t.prefix=safe
      t.short.partial=t.short.partial+#safe
    end
  end
  t.short.pending,t.warmAt=nil,nil
  t.feedback,t.recent,t.outlap=nil,nil,nil
  summary(t,why)
  if severe then t.faults=t.faults+1 end
  if severe and #t.zones>0 then save(t) end
  t.active,t.model,t.zones,t.rows,t.ready,t.prev=nil,nil,{},{},false,nil
  t.stage='重采'
  if t.faults>=2 then
    t.cooldown=2
    t.stage='稳定复核'
  end
  if why=='profile' or why=='finish' or why=='takeover' then
    t.prefix=nil
    t.disabled=true
    t.stage='基线'
  end
  log(t,'interrupt reason=%s failures=%d disabled=%s',why,t.faults,tostring(t.disabled))
end

-- Called before driving, independently of the frame sampler. Only nil and
-- false mean "run". Pause transitions discard unfinished comparisons once.
function T.gate(t,reason,dt,moving)
  if t.disabled then return end
  reason=reason or nil
  if reason and reason~='clock-gap' then t.restoreAge,t.restore,t.closed=nil,nil,nil end
  local terminal=reason=='finish' or reason=='takeover' or reason=='profile'
  if terminal then T.abort(t,reason) return end
  if t.pauseReason~=reason then
    if t.pauseReason then log(t,'pause end reason=%s seconds=%.3f',t.pauseReason,t.pauseAge) end
    t.pauseReason,t.pauseAge=reason,0
    if reason then
      log(t,'pause begin reason=%s',reason)
      t.short.pending,t.warmAt=nil,nil
      t.feedback,t.recent,t.outlap=nil,nil,nil
      if t.ready then T.abort(t,reason) end
    end
  end
  t.paused=reason~=nil
  if reason then
    t.pauseAge=t.pauseAge+dt
    t.pausedSeconds=t.pausedSeconds+dt
  end
  if reason or not moving or t.short.samples~=t.lastWindows then
    if t.stalled and t.short.samples~=t.lastWindows then
      log(t,'health recovered windows=%d',t.short.samples)
      t.stalled=false
    end
    t.lastWindows,t.watch=t.short.samples,0
  else
    -- A diagnostic timeout only. It cannot command an action or change a score.
    t.watch=t.watch+dt
    if t.watch>=15 and not t.stalled then
      t.stalled=true
      log(t,'health warning=no-new-windows seconds=%.2f frames=%d usable=%d',t.watch,t.frames,t.usable)
    end
  end
end

-- Use the same response model in all three passes. Live instrument sampling
-- continues in parallel. Only the next bracket sees its updated estimates.
local function schedule(t,model)
  t.round=t.round+1
  if t.corner then
    for key,h in pairs(t.history) do
      if h.adopted and not t.corner.policies[key] then h.adopted=nil end
    end
  end
  local partial=t.prefix and #t.rows==0
  t.zones=partial and t.prefix or Z.pick(t.rows,t.length,t.round,t.history,false,
    function(z) return not C.blocked(t.corner,z) end)
  t.prefix=nil
  for i=#t.zones,1,-1 do
    local z=t.zones[i]
    local wrap=z.start+z.total>=t.length or z.start<z.speed*.2
    if C.blocked(t.corner,z) or (wrap and t.remaining==3) then table.remove(t.zones,i) end
  end
  if #t.zones==0 then
    local reason=#t.rows<3 and 'insufficient-frames' or 'no-eligible-site'
    log(t,'discovery empty reason=%s frames=%d',reason,#t.rows)
    return
  end
  t.selected=t.selected+#t.zones
  log(t,'discovery selected=%d source=%s',#t.zones,partial and 'partial' or 'full')
  t.fixedSteering=Axle.snapshot(t)
  t.model=assert(R.decode(R.encode(model)))
  for _,z in ipairs(t.zones) do
    local sign=z.kind=='line' and z.gear==2 and -1 or 1
    local scale=z.confidence and (.5+.5*z.confidence) or 1
    if z.kind=='down' then scale=1 end
    local h=t.history[z.key] or {step=steps[z.kind]*sign*scale,wins=0,visits=0}
    if z.priority then
      log(t,'explore site=%s source=%s priority=%.4f predicted=%.3f uncertainty=%.3f',
        z.key,partial and 'partial' or 'full',z.priority,z.prediction,z.uncertainty)
    end
    t.history[z.key]=h
    z.phase,z.step,z.passes=1,h.step,{}
    log(t,'zone round=%d site=%s start=%.2f span=%.2f extra=%.2f at=%.2f step=%.5f',
      t.round,z.key,z.start,z.span,z.pad,z.at,z.step)
  end
  t.stage='参考'
end

-- Official validity is known only after crossing. No result is applied until
-- the covering lap (including a wrapped tail) has been accepted.
function T.cross(t,model,valid,remaining,timed,beam)
  local closed=t.closed
  t.closed=nil
  if t.disabled then return end
  -- A verified crossing during a clock pause closes the previous
  -- transaction. T.gate keeps the actuators out of trial mode until resume.
  if t.paused and not (t.pauseReason=='clock-gap' and (timed or beam) and not t.ready) then
    summary(t,'paused')
    if remaining==0 then T.abort(t,'finish') end
    return
  end
  t.restoreAge,t.restore=nil,nil
  t.remaining=remaining
  if t.corner then
    t.corner.comparing=#t.zones>0
    C.cross(t.corner,valid)
    t.corner.comparing=false
  end
  summary(t,valid and 'valid' or 'incomplete')
  if t.cooldown then
    t.cooldown=valid and t.cooldown-1 or 2
    if t.cooldown>0 then return end
    t.faults,t.cooldown,t.stage=0,nil,'重采'
    log(t,'resume after two clean laps')
  end
  if not t.ready then
    -- Discovery on the out-lap never supplies a timed reference. The full
    -- three-pass comparison starts only after crossing with enough budget.
    if t.outlap and not t.prefix and t.early and (not remaining or remaining>=3) then
      local candidates=Z.pick(t.outlap,t.length,t.round+1,t.history,true,
        function(z) return not C.blocked(t.corner,z) end)
      if #candidates>0 then
        t.prefix=candidates
        log(t,'discovery outlap=%d frames=%d',#candidates,#t.outlap)
      end
    end
    if timed and closed and not t.cooldown then Practice.resume(t.practice,closed,remaining) end
    t.outlap,t.started=nil,true
    t.ready,t.rows,t.prev=true,{},nil
    t.short.pending=nil
    if t.practice and t.practice.searching then t.prefix=nil t.stage=timed and closed and '探索' or '采样' end
    if t.prefix and (not remaining or remaining>=3) then schedule(t,model) end
    return
  end
  if not valid then
    T.abort(t,'invalid-lap')
    if not t.cooldown then t.ready=true end
    return
  end
  if t.practice and t.practice.searching then
    Practice.cross(t.practice,remaining)
    t.faults,t.stage=0,'探索'
    if t.practice.searching then
      t.rows={}
      if remaining==0 then T.abort(t,'finish') t.budgetClosed=true end
      return
    end
  end
  local done=#t.zones>0
  for _,z in ipairs(t.zones) do
    if z.phase<=3 then done=false end
  end
  if done then
    for _,z in ipairs(t.zones) do if not z.cancelled then result(t,z) end end
    t.faults=0
    if t.corner and t.corner.clean>=2 then C.cross(t.corner,true) end
    save(t)
    t.model,t.zones=nil,{}
  end
  if #t.zones==0 then
    if not remaining or remaining>=3 then schedule(t,model)
    elseif remaining>0 then log(t,'discovery skipped reason=lap-budget remaining=%d',remaining) end
  end
  t.rows={}
  if remaining==0 then T.abort(t,'finish') t.budgetClosed=true end
end

local function finishPass(t,z)
  X.effect(z)
  if z.phase==2 and z.effect then
    X.record(t.short,z,t.history[z.key],t.log)
    if z.cue then
      local a=z.cue
      log(t,'axle site=%s front=%.3f rear=%.3f transfer=%.3f',z.key,a.front,a.rear,a.transfer)
    end
    if z.kind=='exit' then
      log(t,'response site=%s evidence=%d weight=%.3f accel=%.3f unwind=%.4f yaw=%s prior=%.3f sent=%.3f',
        z.key,z.n or 0,z.weight or 0,z.accel or 0,z.unwind or 0,
        z.yaw and ('%.3f'):format(z.yaw) or 'NA',z.prior or 0,z.sent or 0)
    end
  end
  local pass={context=t.context..'/'..t.round..'/'..z.key,
    action=z.phase==2 and 'trial' or 'reference',frames=z.frames,outcome='ok'}
  if z.phase==2 and not z.used then pass.outcome='inactive' end
  local measured={}
  for k=1,3 do
    local gate={length=z.length,start=z.start,span=z.span+z.pad*(k-1)/2,
      maxGap=z.maxGap,maxRate=z.maxRate}
    measured[k]=E.measure(gate,pass)
  end
  if z.phase==2 and z.kind=='up' then
    log(t,'shift site=%s threshold=%s delta=%s spread=%s',z.key,tostring(z.threshold),tostring(z.delta),tostring(z.noise))
  end
  z.passes[z.phase]=measured
  log(t,'pass round=%d site=%s phase=%d frames=%d seconds=%.4f reason=%s changed=%s',
    t.round,z.key,z.phase,#z.frames,measured[1].seconds or -1,measured[1].reason or '-',tostring(z.used==true))
  z.frames,z.used,z.phase,t.active=nil,nil,z.phase+1,nil
end

-- Samples include both requested and actual pedals. A frame before each
-- gate is retained for interpolation. Never synthesize an absent heading.
local function observe(t,f)
  t.frames=t.frames+1
  X.observe(t.short,f)
  Exit.observe(t,f)
  if t.ready then Practice.sample(t.practice,f) end
  if f.rawGas and f.rawGas>=.99 and f.baseGas and f.baseGas<f.rawGas and f.filter=='combined' then
    t.limited=(t.limited or 0)+1
    if (f.exitRoom or 0)>.02 then t.eligible=(t.eligible or 0)+1 end
  end
  if (f.carryRoom or 0)>.04 then t.roomCount=(t.roomCount or 0)+1 end
  if f.gasTest=='carry' then t.carry=(t.carry or 0)+1 end
  if f.gasTest=='carry-reuse' then t.carryReuse=(t.carryReuse or 0)+1 end
  if f.gasTest=='exit' then t.tested=(t.tested or 0)+1 end
  if f.gasTest=='exit-reuse' then t.reused=(t.reused or 0)+1 end
  if f.forecast then t.usable=t.usable+1 end
end
function T.frame(t,f)
  if t.disabled or t.paused then return end
  -- Warm-up and regrouping can inform short predictions but cannot act
  -- as a clean comparison lap. Sampling is independent of the render rate.
  if not t.ready then
    if not t.warmAt or f.time-t.warmAt>=.05 then
      observe(t,f)
      if t.early and not t.prefix and not t.started then
        local a=t.outlap or {}
        local p=a[#a]
        if p and (f.time-p.time>.20 or f.distance<p.distance
          or f.distance-p.distance>180*(f.time-p.time)) then
          -- The crossing frame is reported before cross(). Keep the prior
          -- contiguous segment and do not concatenate two different passes.
          if p.distance>t.length*.95 and f.distance<t.length*.05
             and f.time-p.time<=.20 and t.length-p.distance+f.distance<=180*(f.time-p.time) then
            t.warmAt=f.time
            return
          end
          a={}
        end
        if #a<12000 and f.speed>5 then a[#a+1]=f end
        t.outlap=a
      end
      t.warmAt=f.time
    end
    return
  end
  local p=t.prev
  if p then
    local dt=f.time-p.time
    if dt>.20 or dt<0 then T.abort(t,'clock-gap') return end
    if dt<.05-1e-6 then return end
    local ds=(f.distance-p.distance+t.length/2)%t.length-t.length/2
    if ds<0 or ds>180*dt then T.abort(t,'discontinuity') return end
    for _,z in ipairs(t.zones) do
      if z.phase<=3 then
        if not z.frames and ds>0 and (z.start-p.distance)%t.length<=ds then
          z.frames,z.travel={p},-((z.start-p.distance)%t.length)
          t.active=z
          t.stage=({'参考','试探','复核'})[z.phase]
        end
        if z.frames then
          if z.phase==2 and f.gasTest==z.kind and t.feedback and t.feedback.axles and t.feedback.axles.ready then
            z.cue=t.feedback.axles
          end
          if z.phase==2 and z.kind=='exit' and f.gasTest=='exit' and t.feedback then
            z.n=(z.n or 0)+1
            local w=t.feedback
            z.weight,z.accel,z.unwind,z.yaw=w.weight,w.accel,w.unwind,w.yaw
            z.prior,z.sent=f.baseGas,f.gas
          end
          z.frames[#z.frames+1]=f
          z.travel=z.travel+ds
          log(t,'F %d %s %d %.4f %.3f %.2f %.3f %.4f %d %.0f %.3f %.3f %.3f %.3f %.3f %s %s',
            t.round,z.key,z.phase,f.time,f.distance,f.speed,f.offset,f.heading,f.gear,f.rpm,
            f.steer,f.gas,f.brake,f.observedGas,f.observedBrake,f.limit,f.filter)
          if z.travel>=z.total then finishPass(t,z) end
        end
      end
    end
  end
  observe(t,f)
  if #t.rows>=12000 then T.abort(t,'overflow') return end
  t.rows[#t.rows+1]=f
  t.prev=f
end

-- A trial acts only inside its own window. All physical guards run afterwards.
function T.prepare(t,d,c)
  d.probe=nil
  local z=t.active
  if not z or z.phase~=2 or t.disabled or t.paused or not t.ready or C.blocked(t.corner,z) then return end
  local x=(c.s*t.length-z.at+t.length/2)%t.length-t.length/2
  local duration=({carry=.85,exit=1.25,line=1.65,rotate=.6,corner=2.0,light=1.3,joint=1.3,point=.25,build=1.55,peak=1.3,release=4,gas=1.25,up=.6,down=3.8})[z.kind]
  if x< -min(z.lead*.75,z.speed*((z.kind=='corner' or z.kind=='line') and 3 or .85)) or x>min(z.span-z.lead-8,z.speed*duration) then return end
  z.x=x
  d.probe=z
end
return T
