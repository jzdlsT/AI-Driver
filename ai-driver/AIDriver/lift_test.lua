-- Solo, session-only comparison of easing a brief brake or retaining drive.
-- Keep approach, action and exit free from simultaneous load/line changes.
local L={}
local Course=require('./course')
local Line=require('./line_search')
local min,max,abs=math.min,math.max,math.abs
local function unit(x) return max(0,min(1,x)) end

function L.sample(a,f,x)
  if f.interrupted or not f.observedGas or not f.observedBrake then return end
  if x then
    a.bins=a.bins or {}
    local i=math.floor(6*x)
    local h=a.bins[i] or {n=0,cmd=0,actual=0}
    h.n=h.n+1
    h.cmd=h.cmd+f.gas-f.brake
    h.actual=h.actual+f.observedGas-f.observedBrake
    h.active=h.active or f.liftActive
    a.bins[i]=h
  end
  a.room=(a.room or 0)+(f.liftRoom or 0)
  a.peak=max(a.peak or 0,f.brake,f.observedBrake)
  if f.speed<12 or abs(f.steer)>.16 then return end
  if f.observedBrake>.015 and f.observedBrake<.27 and f.brake<.27 then
    a.light=(a.light or 0)+1
  elseif f.observedBrake<.01 and f.observedGas<.06 and f.gas<.08 then
    a.float=(a.float or 0)+1
  end
  if f.gas>.65 and f.observedGas>.55 then a.power=true end
end

function L.locked(m,i)
  local z=m.lift
  return z and i>=z.i-1 and i<=z.i+3
end

function L.cancel(m,i)
  if not i or L.locked(m,i) then m.lift=nil end
  if i then m.cells[i].relief=nil end
end

local function site(rows,i)
  local a,b,c=rows[i],rows[i+1],rows[i+2]
  if not a or not b or not c or a.badLine or b.badLine or c.badLine or not a.peak
      or a.n<4 or b.n<4 or c.n<4 or a.peak>.36 or (a.light or 0)+(a.float or 0)<3
      or not b.power and not c.power then return end
  if (a.room or 0)<.04 or a.room/a.n<.003 then return end
  return a.room*(1+math.sqrt(a.light or 0))/(a.n*(1+5*a.steer/a.n))
end

local function evaluate(m,z,r)
  local a=z.ref
  local reason='unmatched'
  local evidence=''
  if z.used and abs(r.vIn-a.vIn)<1.4 and abs(r.entry-a.entry)<.55 then
    local cmd=r.localGas-a.localGas+a.localBrake-r.localBrake
    local actual=r.actualGas-a.actualGas+a.actualBrake-r.actualBrake
    -- The driver may brake again downstream. Compare the active part
    -- against the same distance bins, and time the entire exit.
    if a.bins and r.bins then
      local count=0
      cmd,actual=0,0
      for i=0,5 do
        local p,q=a.bins[i],r.bins[i]
        if p and q and q.active then
          count=count+q.n
          cmd=cmd+q.cmd-p.cmd*q.n/p.n
          actual=actual+q.actual-p.actual*q.n/p.n
        end
      end
      evidence=(' frames=%d'):format(count)
      if count<3 then cmd,actual=0,0
      else cmd,actual=cmd/count,actual/count end
    end
    evidence=evidence..(' command=%.4f observed=%.4f'):format(cmd,actual)
    if cmd>.005 and actual>.004 then
      local advantage=max(0,r.vIn-a.vIn)/max(5,a.vIn)
      local win=(a.seconds-r.seconds)/a.seconds>advantage+.003 and r.vOut>=a.vOut-.35
      reason=win and 'faster' or 'reject'
      local cell=m.cells[z.i]
      if win then cell.relief=z.amount end
      cell.increment=z.step*(win and 1.1 or .5)
    else reason='unobserved' end
  elseif not z.used then reason='blocked' end
  m.log(('lift cell=%d result=%s executed=%s dt=%.3f exit=%.2f'):format(
    z.i,reason,tostring(z.used==true),a.seconds-r.seconds,r.vOut-a.vOut)..evidence)
end

function L.cross(m,remaining,partial,window)
  local z=m.lift
  if z then
    local r=window(m.rows,z.i,m.n)
    if not r or not r.entry or m.rows[z.i].badLine or m.rows[z.i+1].badLine or m.rows[z.i+2].badLine then
      if partial and (not remaining or remaining>=(z.ref and 1 or 2)) then z.used=nil return end
      m.log(('lift cell=%d result=incomplete'):format(z.i))
    elseif z.ref then
      evaluate(m,z,r)
    elseif site(m.rows,z.i) and (not remaining or remaining>=1) then
      z.ref=r
      m.log(('lift trial=%d amount=%.3f'):format(z.i,z.amount))
      return
    else m.log(('lift cell=%d result=changed'):format(z.i)) end
    m.lift=nil
    return
  end
  if partial or (remaining and remaining<2) then return end
  local round=m.round or 0
  if round<8 then return end
  local best=0
  for i=1,m.n-4 do
    local demand=site(m.rows,i)
    local cell=m.cells[i]
    if demand and m.rows[i].first and (cell.increment or 1)>.015 and (cell.relief or 0)<1 then
      local eligible=true
      local fresh=0
      for j=i-1,i+3 do
        local c=m.cells[j]
        if c.watch or c.hold or Line.locked(m,j) then eligible=false end
        if c.fresh then fresh=fresh+1 end
      end
      local score=demand/(1+(cell.attempts or 0)*3+fresh*2)
      if eligible and score>best and (fresh<=1 or remaining and remaining<=3) then
        local step=cell.increment or .45
        m.lift={i=i,amount=min(1,(cell.relief or 0)+step),step=step}
        best=score
      end
    end
  end
  z=m.lift
  if z then
    local c=m.cells[z.i]
    c.attempts=(c.attempts or 0)+1
    for j=z.i-1,z.i+3 do
      c=m.cells[j]
      c.value,c.pending,c.ref,c.used,c.probe,c.wait=c.base,nil,nil,nil,nil,nil
    end
    m.log(('lift reference=%d'):format(z.i))
  end
end

-- Only modify the raw request, never a final command. The outer controller
-- still applies its grip, pressure release, actuator and recovery limits.
function L.apply(m,d,c,g,b,spare)
  d.liftPending,d.liftRoom=nil,0
  if not m or not (d.trials or d.recalled).ready or d.probe or c.v<12 or c.gear<1
      or c.disconnected or c.assisted or d.locked or d.gap or d.urgent
      or c.unstable or (c.spin or 0)>.04 or d.slip>1 or abs(d.beta or 0)>.03
      or abs(d.error)>1.3 or abs(d.steer)>.16 or d.recovery or d.finishing
      or c.pit or c.override or d.merging or d.stopAfter then return g,b end
  local x=Course.x(m,c.s*d.t.length)
  local i=math.floor(x)%m.n
  local cell=m.cells[i]
  if cell.watch or cell.hold then return g,b end
  -- Estimate executable room with the same grip envelope used by the
  -- controller. In particular, do not rank by time at zero throttle.
  local weight=unit(5*min(x%1,1-x%1))
  local room=1-d.utilization^2
  local combined=unit(math.sqrt(.5*(room+math.sqrt(room*room+.024))))
  local less,more=0,0
  if b>0 and b<.27 and d.brake<.27 and (not d.committed or
      (d.entryDecel or 0)<.45*d.stopping and (d.decelGap or 0)==0) then
    less=weight*b*unit((.27-b)/.12)*unit(1+spare/max(1,d.stopping))
  elseif b==0 and d.brake==0 and (d.release or 0)<=0 and not d.committed and g<.5 then
    local coast=max(.2,d.coast or 0)
    more=weight*combined*(.5-g)*unit(1+spare/(coast+1))
  end
  d.liftRoom=less+more
  local z=m.lift
  local trial=z and z.i==i and z.ref and z
  local amount=trial and trial.amount or cell.relief
  if not amount then return g,b end
  local ng,nb=g+amount*more,b-amount*less
  if g+.001<ng or b-.001>nb then
    d.pedal063=trial and 'lift' or 'learned-lift'
    if trial then d.liftPending={z=z,g=g,b=b} end
  end
  return ng,nb
end

function L.executed(d,g,b)
  local p=d.liftPending
  if p and (p.b>0 and b<p.b-.001 and g==0 or p.b==0 and g>p.g+.001 and b==0) then p.z.used=true end
  d.liftPending=nil
end
return L
