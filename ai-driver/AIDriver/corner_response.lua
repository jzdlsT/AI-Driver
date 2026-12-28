-- Engineering session guard. No raw wheel/pose data is serialized or fed
-- into the driver-visible response learner. Position is only a lookup key.
local C={}
local min,max,abs=math.min,math.max,math.abs
function C.new(length,logger)
  return {length=length,log=logger,areas={},evidence={},cells={},policies={},history={},approaches={}}
end

-- Estimate the upstream approach from the speed and braking actually seen.
-- Do not classify a stall, exit spin or a clean slide as a missed entry.
local function missed(m,d,c,s)
  local speed,pressure,upstream=c.v,0,0
  for _,p in ipairs(m.history) do
    local age=d.time-p.time
    if age>=0 and age<9 and (s-p.at)%m.length<min(600,m.length*.45) then
      speed=max(speed,p.v)
      if age<4 then pressure=max(pressure,p.brake) end
      -- A long slide may carry the car beyond the four-second pedal
      -- history. Require a faster, braked entry inside its stopping horizon.
      local run=(s-p.at)%m.length
      if p.v>c.v+5 and run<p.v^2/(1.3*max(3,d.ax052 or 6))+p.v*.65+35 then
        upstream=max(upstream,p.brake)
      end
    end
  end
  if speed<20 or max(pressure,upstream)<.1 or d.gap or d.discontinuity or c.gear==-1 or c.v<3
    or (c.spin or 0)>.12 and (d.gas or 0)>.3 then return end
  local reach=min(m.length*.44,speed^2/(1.3*max(3,d.ax052 or 6))+speed*.65+35)
  local a={at=s,reach=reach,loss=.20}
  for i=#m.approaches,1,-1 do
    local h=m.approaches[i]
    if abs((s-h.at+m.length/2)%m.length-m.length/2)<min(80,m.length*.1) then
      a.loss=min(.35,h.loss+.12)
      table.remove(m.approaches,i)
    end
  end
  m.approaches[#m.approaches+1]=a
  m.log(('guard approach=%.1f reach=%.1f peak=%.1f reduction=%.3f'):format(s,reach,speed,a.loss))
end

function C.brakeScale(m,s)
  local scale=1
  for _,a in ipairs(m.approaches or {}) do
    local x=(a.at-s)%m.length
    local w=min(1,max(0,(1-x/a.reach)*4),x/30)
    scale=min(scale,1-a.loss*w)
  end
  return scale
end

function C.blocked(m,z)
  if not m or (m.clean or 0)>=2 then return false end
  for _,a in ipairs(m.approaches or {}) do
    -- Include the intervention window, also across start/finish.
    local start=z.start or z.at
    if (a.at+40-start)%m.length<a.reach+40+(z.total or 0) then return true end
  end
  return false
end

-- Recovery is enough to trigger protection. A legal slide needs sustained
-- control difficulty as corroboration. A clean wide line alone is allowed.
function C.observe(m,d,c,dt)
  local s=c.s*m.length
  local recovery=d.recovery~=nil
  if d.gap then m.history={} end
  -- Longer speed history for entry distance, short action history for attribution.
  if not recovery and (not m.at or d.time-m.at>=.09) then
    m.at=d.time
    m.history[#m.history+1]={at=s,v=c.v,gas=d.gas or 0,brake=d.brake or 0,gear=c.gear,time=d.time}
    if #m.history>102 then table.remove(m.history,1) end
  end
  local turn=abs(d.steer or 0)
  local correcting=turn>.06 and (d.steer or 0)*(m.prev or 0)<0
  if turn>.06 then m.prev=d.steer end
  if correcting then m.correct=.55 else m.correct=max(0,(m.correct or 0)-dt) end
  local slip=(d.slip or 0)>1.03 or abs(d.beta or 0)>.07
  local costly=slip and (abs(d.error or 0)>1.1 or m.correct>0 or (d.diverging or 0)>.65)
  m.duration=costly and (m.duration or 0)+min(.05,dt) or 0
  if recovery and m.recovering then return end
  m.recovering=recovery
  if not recovery and m.duration<.14 then return end
  local cell=math.floor(s/60)
  if not recovery and m.last and d.time-m.last<2 then return end
  m.last=d.time
  local a=m.areas[cell] or {hits=0}
  if a.lap==d.lap and (not recovery or a.rescue==d.lap) then return end
  if recovery then a.rescue=d.lap missed(m,d,c,s) end
  a.lap,a.hits=d.lap,a.hits+1
  m.areas[cell]=a
  local gas,brake,down=0,0,false
  for _,h in ipairs(m.history) do
    if d.time-h.time<1.25 then
      gas,brake=max(gas,h.gas),max(brake,h.brake)
      if h.gear and c.gear and h.gear>c.gear then down=true end
    end
  end
  local action=(c.spin or 0)>.09 and gas>.3 and 'traction' or down and 'down'
    or brake>.15 and 'entry' or 'turn'
  m.clean=0
  for key,item in pairs(m.policies) do
    if abs((s-item.at+m.length/2)%m.length-m.length/2)<max(60,c.v*3) or
        ((item.kind=='gas' or item.kind=='exit' or item.kind=='carry') and C.blocked(m,item)) then
      m.policies[key]=nil
    end
  end
  if (a.penalty or 0)>=.48 then return recovery end
  local severity=recovery and .18 or (a.hits==1 and .065 or .09)
  a.penalty=min(.48,(a.penalty or 0)+severity)
  local reach=max(45,c.v*2.4,c.v*c.v/13+c.v*.45)
  for j=-math.ceil(reach/5),8 do
    local key=math.floor(((s+j*5)%m.length)/5)
    local weight=1-abs(j*5)/(j<0 and reach+5 or 45)
    local loss=a.penalty*max(0,weight)
    local old=m.cells[key]
    if not old or old.loss<=loss then
      m.cells[key]={loss=loss,action=action,lap=d.lap}
    end
  end
  for key,e in pairs(m.evidence) do
    if abs((s-e.at+m.length/2)%m.length-m.length/2)<e.range+reach then
      m.evidence[key]=nil
    end
  end
  m.log(('guard at=%.1f hit=%d recovery=%s reduction=%.3f recent=%s'):format(s,a.hits,tostring(recovery),a.penalty,action))
  return true
end

-- Local engineering factors are conditioned on speed. Learn no aero
-- coefficient from lateral acceleration. Require replicated timing gains.
function C.cross(m,valid)
  m.clean=valid and min(2,(m.clean or 0)+1) or 0
  if m.clean>=2 and not m.comparing then
    for i=#m.approaches,1,-1 do
      local a=m.approaches[i]
      a.loss=a.loss*.80
      if a.loss<.01 then table.remove(m.approaches,i) end
    end
    for k,h in pairs(m.cells) do
      h.loss=h.loss*.88
      if h.loss<.005 then m.cells[k]=nil end
    end
    for _,a in pairs(m.areas) do a.penalty=(a.penalty or 0)*.88 end
  end
end
function C.confirm(m,z)
  local key=z.key
  local prior=m.evidence[key]
  local change=(prior and prior.scale or 0)+(z.applied or z.step)
  m.evidence[key]={at=z.at,scale=change,speed=z.speed,range=max(25,z.speed*1.6)}
  m.log(('repeat site=%s speed=%.2f change=%.4f'):format(key,z.speed,change))
end
function C.factor(m,s,v,z)
  local loss=m.cells[math.floor((s%m.length)/5)]
  loss=loss and loss.loss or 0
  local change=0
  for _,e in pairs(m.evidence) do
    local dist=abs((s-e.at+m.length/2)%m.length-m.length/2)
    local w=max(0,1-dist/e.range)*max(0,1-abs(v-e.speed)/max(5,e.speed*.28))
    change=max(change,w*e.scale)
  end
  local reference=1-loss+change
  if z and z.kind=='corner' and (loss==0 or (m.clean or 0)>=2) then
    local dist=abs((s-z.at+m.length/2)%m.length-m.length/2)
    local w=max(0,1-dist/max(25,z.speed*1.6))
    if w>0 then
      local step=loss>0 and min(z.step,.04) or z.step
      return reference+step*w,step
    end
  end
  return reference
end
return C
