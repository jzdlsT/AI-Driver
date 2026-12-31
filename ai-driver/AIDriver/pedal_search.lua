-- Local driver experiments during load discovery. No game dependencies.
-- One input per site, bounded to the reference cell, scored over its exit.
local S={}
local Course=require('./course')
local Groups=require('./group_search')
local Lift=require('./lift_test')
local min,max,abs=math.min,math.max,math.abs
local function unit(x) return max(0,min(1,x)) end

function S.observe(a,f)
  a.vIn=a.vIn or f.speed
  a.vOut=f.speed
  if f.interrupted or not f.observedGas or not f.observedBrake then return end
  if f.speed<10 or abs(f.steer)>.14 then return end
  if f.brake>.14 and f.brake<.8 and abs(f.steer)<.05 then
    a.press=(a.press or 0)+1
  elseif f.brake==0 and f.filter=='none' and f.gas<.9 and f.rawGas and f.rawGas<.92 then
    a.lifts=(a.lifts or 0)+1
    if f.rawGas<.05 and f.observedGas<.1 then a.coasts=(a.coasts or 0)+1 end
  end
end

function S.offer(c,r,support)
  if c.rest then c.rest=nil return false end
  if c.bad or c.hold or c.pending or not r.vIn or r.vIn<10 then return false end
  local kind
  if r.press>=3 and support>.32 then kind='press'
  elseif r.lifts>=3 and r.localBrake<.025 then kind='hold' end
  if not kind then return false end
  -- Let the broad load test go first where it is still informative.
  if r.need>=.035 and not c.stalled and not
    (kind=='hold' and (r.coasts or 0)>=3 and r.localGas<.45 and (c.visits or 0)>=3) then return false end
  local step=(c.step or {})[kind] or (.12+.18*support)
  local accepted=c.learned and c.learned[kind] or 0
  if step<.012 or accepted>=1 then return false end
  c.probe={kind=kind,ref=r,step=min(step,1-accepted)}
  return true
end

function S.score(m,c,r,i)
  local p=c.probe
  if not p then return end
  c.probe,c.rest=nil,true
  local a,k=p.ref,p.kind
  local pressure=k=='press'
  local decision='unmatched'
  if r and p.used and r.vIn and abs(a.vIn-r.vIn)<=1.4 then
    local command=pressure and r.localBrake-a.localBrake or r.localGas-a.localGas
    local actual=pressure and r.actualBrake-a.actualBrake or r.actualGas-a.actualGas
    if command>.006 and actual>.004 then
      -- Test against a comparable entry. A rolling start advantage is
      -- not counted as a local win. Do not buy time by ruining the exit.
      local gain=(a.seconds-r.seconds)/a.seconds-max(0,r.vIn-a.vIn)/max(5,a.vIn)
      local win=gain>.003 and r.vOut>=a.vOut-.45
      decision=win and 'faster' or 'reject'
      c.step=c.step or {}
      c.step[k]=p.step*(win and 1.12 or .5)
      if win then
        c.learned=c.learned or {}
        c.learned[k]=(c.learned[k] or 0)+p.step
      end
    else decision='unobserved' end
  end
  m.log(('practice pedal=%s cell=%d applied=%s result=%s step=%.3f dt=%.3f dv=%.2f'):format(
    k,i,tostring(p.used==true),decision,p.step,r and a.seconds-r.seconds or 0,r and r.vOut-a.vOut or 0))
end

-- Apply only during stable solo discovery, upstream of all final guards.
function S.apply(m,d,c,g,b,spare,brake)
  d.pedal063,d.pending063,d.pedalBlock=nil,nil,nil
  if m then d.pedalBlock="state" end
  if not m or not (d.trials or d.recalled).ready or d.probe or c.v<10
      or c.disconnected or c.assisted or c.gear<1 or d.locked or d.gap
      or c.unstable or (c.spin or 0)>.04 or d.slip>1 or abs(d.beta or 0)>.03
      or abs(d.error)>1.3 or abs(d.steer)>.14 then return g,b end
  local x=Course.x(m,c.s*d.t.length)
  local cell=m.cells[math.floor(x)%m.n]
  d.pedalBlock=nil
  if not cell or cell.hold then return g,b end
  local kind=b>0 and 'press' or 'hold'
  local pair=m.grid and Groups.probe(m,math.floor(x)%m.n,kind)
  if not (pair or cell.probe or cell.learned) then return g,b end
  local probe=pair or cell.probe and cell.probe.kind==kind and cell.probe
  local amount=(cell.learned and cell.learned[kind] or 0)+(probe and probe.step or 0)
  if amount<=0 then d.pedalBlock="mismatch" return g,b end
  d.pedalBlock="reserve"
  local w=amount*unit(5*min(x%1,1-x%1))*unit(1-d.utilization^2)
  local ng,nb=g,b
  if b>0 then
    if d.committed and b>.1 and b>=d.brake and abs(d.steer)<.05 then
      nb=min(brake/d.stopping,b+w*b*(1-b))
    end
  elseif spare>-.5 and not d.committed and d.brake==0 and (d.release or 0)<=0 then
    ng=g+w*(1-g)*(spare>0 and unit(spare) or 0)
    if g<.05 then ng=max(ng,g+w*(1-g)*unit((spare+.5)/1.5)) end
  end
  if ng-g>.001 or nb-b>.001 then
    d.pedal063,d.pedalBlock=kind,nil
    -- Require a downstream command before marking a proposal as applied.
    if probe then d.pending063={probe=probe,gas=g,brake=b} end
  end
  return ng,nb
end
function S.executed(d,gas,brake)
  Lift.executed(d,gas,brake)
  local p=d.pending063
  if p and ((p.probe.kind=='hold' and gas>p.gas+.001 and brake==0)
    or (p.probe.kind=='press' and brake>p.brake+.001 and gas==0)) then p.probe.used=true end
  d.pending063=nil
end
return S
