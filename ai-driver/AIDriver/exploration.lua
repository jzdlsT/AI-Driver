-- Short-lived S experiment memory. No filesystem, SDK or demonstration input.
-- Only clock, dash, own controls and prior response estimates in this predictor.
-- The engineering scheduler separately attaches its results to route windows.
local X={}
local min,max,abs,sqrt,floor=math.min,math.max,math.abs,math.sqrt,math.floor
local function unit(x) return min(1,max(0,x)) end
local function update(r,value)
  r.n=r.n+1
  local delta=value-r.mean
  r.mean=r.mean+delta/r.n
  r.m2=r.m2+delta*(value-r.mean)
end
local function stats() return {n=0,mean=0,m2=0} end
function X.new()
  return {bins={},samples=0,error=0,attempts=0,executed=0,blocked=0,partial=0}
end
local function cell(m,v,gear,gas,brake,steer)
  local kind=brake>.04 and 2 or gas>.08 and 1 or 0
  local key=(((gear*20+min(19,floor(v/8)))*3+kind)*3+min(2,floor(abs(steer)*15)))
  local r=m.bins[key]
  if not r then r={res=stats(),turn=stats(),feel=stats()} m.bins[key]=r end
  return r
end
-- Hold a prediction fixed until the observation arrives. Compare against
-- the integrated pedal inputs, avoiding acceleration labels on shifts.
function X.observe(m,f)
  if f.interrupted or f.status~='ok' or f.gear<1 or f.speed<5 or not f.drive
      or not f.stop or not f.drag then m.pending=nil return end
  local v=floor(f.speed*3.6+.5)/3.6
  local w=m.pending
  if w then
    local dt=f.time-w.last
    if dt<=0 or dt>.20 or w.gear~=f.gear or abs(f.gas-w.gas)>.22
        or abs(f.brake-w.brake)>.18 or abs(f.steer-w.steer)>.09 then
      w=nil m.pending=nil
    else
      w.sum=w.sum+dt*w.prior
      w.last=f.time
      local elapsed=f.time-w.time
      if elapsed>=.35 then
        local residual=(v-w.v-w.sum)/elapsed
        if abs(residual)<25 then
          m.samples=m.samples+1
          m.error=m.error+abs(residual-w.bias)
          update(w.cell.res,residual)
          update(w.cell.turn,abs(f.steer-w.steer))
          if w.ffb and f.ffb then update(w.cell.feel,abs(f.ffb-w.ffb)) end
        end
        w=nil m.pending=nil
      end
    end
  end
  local r=cell(m,v,f.gear,f.gas,f.brake,f.steer)
  local n=r.res.n
  local bias=r.res.mean*n/(n+3)
  local sigma=sqrt((r.res.m2+4)/(n+1))
  local prior=f.drive*f.gas-f.stop*f.brake-f.drag*(1-f.gas)
  f.forecast={accel=prior+bias,uncertainty=sigma/sqrt(n+1),noise=sigma,
    turn=r.turn.mean,feel=r.feel.n>0 and r.feel.mean or 0,novelty=1/sqrt(n+1),bias=bias}
  if not w then
    w={time=f.time,last=f.time,v=v,ffb=f.ffb,gear=f.gear,gas=f.gas,brake=f.brake,
      steer=f.steer,bias=bias,cell=r,sum=0}
    m.pending=w
  end
  w.prior=prior
end

-- Estimate value of information versus uncertainty and controllability.
-- This ranks questions only. Timing at a matched exit decides adoption.
function X.rank(z,f,h,quality)
  local q=f.forecast
  if not q then return z.rank end
  local count=h and h.visits or 0
  local denied=h and h.blocked or 0
  local potential=quality/6
  local response=(z.kind=='gas' or z.kind=='exit') and f.drive or f.stop
  if z.kind=='exit' then potential=potential+unit(f.exitRoom) end
  if z.kind=='gas' then potential=potential+unit((f.drive-q.accel)/max(1,f.drive)) end
  if z.kind=='build' and q.bias>0 then potential=potential+unit(q.bias/response) end
  local room=1/(1+8*q.turn+q.feel+q.noise/max(1,response))
  local learn=unit(q.uncertainty/2)+q.novelty+unit(abs(q.bias)/max(1,response))
  local score=(potential+learn)*room/sqrt(count+1)
  z.confidence=room
  z.priority=score
  z.prediction=q.accel
  z.uncertainty=q.uncertainty
  -- Round order only breaks near ties. Failed interventions lose priority.
  return -10*score+min(4,denied)*5+z.rank*.009-(h and (h.wins==1 or h.small) and 100 or 0)
end

local pedals={carry=true,exit=true,gas=true,light=true,build=true,peak=true,joint=true,point=true,release=true}
local function signed(z,f)
  if z.kind=='gas' or z.kind=='exit' then return f.gas,f.observedGas end
  local sign=(z.kind=='build' or z.kind=='joint') and 1 or -1
  return sign*f.brake,f.observedBrake and sign*f.observedBrake
end

-- Match the two traces by progress from the same entry, not by frame index.
-- An actual response can lag the command. Integrate both over a common
-- stretch including a short settling distance. Never infer a change from
-- a single sample, a shift, simultaneous braking, or a missing pedal.
function X.effect(z)
  if not pedals[z.kind] then return end
  local changed=z.used
  if z.phase==1 then z.baseline=z.frames return end
  if z.phase~=2 then return end
  local ref=z.baseline
  local evidence={applied=false,cause=z.denied or 'no-command',command=0,actual=0,n=0}
  z.effect=evidence
  z.baseline=nil
  if not changed or not ref or #ref<2 then return end
  local function offset(f) return (f.distance-z.at+z.length/2)%z.length-z.length/2 end
  local function pos(f) return (f.distance-z.start+z.length*.1)%z.length-z.length*.1 end
  local idx=2
  local width=z.speed*(z.kind=='release' and 4.25 or z.kind=='point' and .35 or 1.8)
  local cover,responses,cmd,real=0,0,0,0
  local lastCommand,lastRequest
  local lifted=0
  local previousFrame
  local prev,area,actualArea=nil,0,0
  for _,f in ipairs(z.frames) do
    local x=offset(f)
    if prev and prev.frame~=previousFrame then prev=nil end
    previousFrame=f
    if f.pedalTrial then lastRequest=f.time end
    local affected=f.pedalTrial==nil or lastRequest and f.time-lastRequest<=.20
    if affected and x>=-z.speed*.85 and x<=width and pos(f)>=0 then
      local d=pos(f)
      while idx<#ref and pos(ref[idx])<d do idx=idx+1 end
      local a,b=ref[idx-1],ref[idx]
      local dx=pos(b)-pos(a)
      if dx>0 and d>=pos(a) and d<=pos(b) and f.gear==a.gear and f.gear==b.gear
          and f.gear>0 and not f.interrupted and not a.interrupted and not b.interrupted
          and (z.kind~='carry' or (f.gear==z.gear and max(a.gas,b.gas,f.gas)<.02))
          and ((z.kind~='gas' and z.kind~='exit') or (f.gear==z.gear and max(a.brake,b.brake,f.brake)<.02)) then
        local u=(d-pos(a))/dx
        local ca,va=signed(z,a)
        local cb,vb=signed(z,b)
        local cf,vf=signed(z,f)
        if va and vb and vf then
          local effort=cf-ca-u*(cb-ca)
          local seen=vf-va-u*(vb-va)
          cmd=cmd+effort
          real=real+seen
          evidence.n=evidence.n+1
          if z.kind=='carry' then
            if prev and f.time>prev.time and f.time-prev.time<=.15 then
              local dt=(f.time-prev.time)*.5
              area=area+dt*(effort+prev.command)
              actualArea=actualArea+dt*(seen+prev.actual)
            end
            prev={frame=f,time=f.time,command=effort,actual=seen}
          end
          if (z.kind=='carry' and f.pedalTrial and effort>.005) or (z.kind~='carry' and effort>.012) then
            cover=cover+1
            lastCommand=f.time
            if f.gasTest=='exit' and f.baseGas and f.gas>f.baseGas+.005
                and a.filter=='combined' and b.filter=='combined' then lifted=lifted+1 end
          end
          if seen>.005 and lastCommand and f.time-lastCommand<=.20 then
            responses=responses+1
          end
        end
      end
    end
  end
  evidence.command=cmd/max(1,evidence.n)
  evidence.actual=real/max(1,evidence.n)
  evidence.applied=evidence.n>=3 and cover>=2 and responses>=2 and cmd>.035 and real>max(.025,cmd*.20)
  if z.kind=='carry' then
    -- For tapered pressure, require sustained signed area (pedal seconds)
    -- as well as several matched commands and actuator observations.
    evidence.area,evidence.actualArea=area,actualArea
    evidence.applied=cover>=3 and responses>=3 and area>.0035 and actualArea>max(.0025,area*.20)
    evidence.cause=evidence.applied and 'observed' or evidence.n<3 and 'unmatched'
      or (cover<3 or area<=.0035) and 'filtered' or 'no-response'
    return
  end
  if z.kind=='exit' and lifted<2 then
    evidence.applied,evidence.cause=false,evidence.n<3 and 'unmatched' or 'filtered'
    return
  end
  evidence.cause=evidence.applied and 'observed' or evidence.n<3 and 'unmatched'
    or (cover<2 or cmd<=.035) and 'filtered' or 'no-response'
end

function X.record(m,z,h,log)
  local e=z.effect
  if not e then return end
  m.attempts=m.attempts+1
  local changed=z.used==true
  if changed then m.requests=(m.requests or 0)+1 end
  if e.applied then
    m.executed=m.executed+1
    h.blocked=0
    h.efficacy=unit(e.actual/max(.001,e.command))
  else
    m.blocked=m.blocked+1
    h.blocked=(h.blocked or 0)+1
    z.used=nil
  end
  if e.area then
    log(('release site=%s commandSeconds=%.5f actualSeconds=%.5f'):format(z.key,e.area,e.actualArea))
  end
  log(('effect site=%s samples=%d cmd=%.4f actual=%.4f reason=%s requested=%s'):format(
    z.key,e.n,e.command,e.actual,e.cause,tostring(changed)))
end

-- A small prior only when uncertain. Subsequent steps depend on timing
-- versus noise, not on the number of completed laps.
function X.next(h,z,r)
  if not r or not r.gain or not r.band then return h.step end
  local snr=abs(r.gain)/max(.001,r.band)
  local confidence=z.confidence or .5
  local k=(h.efficacy or 1)*confidence
  if r.decision=='unresolved' then return h.step*(1+.45*k/(1+snr)) end
  if r.decision=='slower' then return h.step/(1+min(3,snr)) end
  return h.step
end
return X
