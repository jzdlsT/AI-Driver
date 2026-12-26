-- Engineering session guard. No raw wheel/pose data is serialized or fed
-- into the driver-visible response learner. Position is only a lookup key.
local C={}
local min,max,abs=math.min,math.max,math.abs
function C.new(length,logger)
  return {length=length,log=logger,areas={},evidence={},cells={}}
end

-- Recovery is enough to trigger protection. A legal slide needs sustained
-- control difficulty as corroboration. A clean wide line alone is allowed.
function C.observe(m,d,c,dt)
  local s=c.s*m.length
  local recovery=d.recovery~=nil
  local turn=abs(d.steer or 0)
  local correcting=turn>.06 and (d.steer or 0)*(m.prev or 0)<0
  if turn>.06 then m.prev=d.steer end
  if correcting then m.correct=.55 else m.correct=max(0,(m.correct or 0)-dt) end
  local slip=(d.slip or 0)>1.03 or abs(d.beta or 0)>.07
  local costly=slip and (abs(d.error or 0)>1.1 or m.correct>0 or (d.diverging or 0)>.65)
  m.duration=costly and (m.duration or 0)+min(.05,dt) or 0
  if not recovery and m.duration<.14 then return end
  local cell=math.floor(s/60)
  if m.last and d.time-m.last<3 then return end
  m.last=d.time
  local a=m.areas[cell] or {hits=0}
  if a.lap==d.lap then return end
  a.lap,a.hits=d.lap,a.hits+1
  m.areas[cell]=a
  if not recovery and a.hits<2 then return end
  if (a.penalty or 0)>=.48 then return end
  local severity=recovery and .14 or .055
  a.penalty=min(.48,(a.penalty or 0)+severity)
  local reach=max(45,c.v*2.4)
  for j=-math.ceil(reach/5),8 do
    local key=math.floor(((s+j*5)%m.length)/5)
    local weight=1-abs(j*5)/(j<0 and reach+5 or 45)
    m.cells[key]=max(m.cells[key] or 0,a.penalty*max(0,weight))
  end
  m.clean=0
  for key,e in pairs(m.evidence) do
    if abs((s-e.at+m.length/2)%m.length-m.length/2)<e.range+reach then
      m.evidence[key]=nil
    end
  end
  m.log(('guard at=%.1f hit=%d recovery=%s reduction=%.3f'):format(s,a.hits,tostring(recovery),a.penalty))
  return true
end

-- Local engineering factors are conditioned on speed. Learn no aero
-- coefficient from lateral acceleration. Require replicated timing gains.
function C.cross(m,valid)
  m.clean=valid and min(2,(m.clean or 0)+1) or 0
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
  loss=loss or 0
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
