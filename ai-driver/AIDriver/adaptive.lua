-- Local, temporary evidence only. No action, target or clock supplied by the shadow models.
local A={}
local abs,min,max=math.abs,math.min,math.max
local function count(m,key)
  local t=m.evidence or {}
  m.evidence=t
  t[key]=(t[key] or 0)+1
end
function A.incident(m,c)
  count(m,'unstable')
  c.soft,c.stale,c.amplify=nil,nil,nil
  c.danger=true
end
local function changed(a,r)
  return a and ((a.vIn and r.vIn and abs(a.vIn-r.vIn)>1.4)
    or abs(a.steer-r.steer)>.06 or abs(a.need-r.need)>.22)
end
function A.step(m,c,r,step)
  if r.need<.035 then c.soft=nil count(m,'lowDemand') return end
  if c.soft then
    if changed(c.soft.ref,r) or c.soft.life<=0 then
      c.soft=nil
      count(m,'reopened')
    else
      c.soft.life=c.soft.life-1
      step=min(step,(c.soft.value-c.base)*.5)
    end
  elseif c.amplify then
    -- Noisy or ineffective probes may use more of the available bracket.
    step=step*c.amplify
  end
  if c.bad then
    if not c.danger then count(m,'unknown') end
    local width=c.bad-c.base
    step=min(step,width*(c.amplify and .75 or .5))
  end
  -- Ask whether a change is resolvable in observed pedal units. A new
  -- bracket gets a trial even when narrower than the former 0.02 cutoff.
  if c.base+step<=c.base or c.slope and step*c.slope<max(.002,c.noise or 0) and (c.stale or 0)>=2 then
    c.stalled,c.defer,c.stale=true,1,0
    count(m,'belowNoise')
    return
  end
  if step<.01 then count(m,'fine') end
  count(m,'issued')
  return step
end
function A.evaluate(m,c,old,r,acted,gain,dg,db)
  local noise=abs((r.g-r.gas)-(old.g-old.gas))+abs((r.b-r.brake)-(old.b-old.brake))
  c.noise=.75*(c.noise or 0)+.25*noise
  if not acted then
    count(m,'notSeen')
    c.stale=(c.stale or 0)+1
    if c.used and abs(dg)<=.008 and abs(db)<=.006 then
      c.amplify=1+min(.5,.12*c.stale+2*c.noise)
    end
    return nil
  end
  c.stale,c.amplify=0,nil
  if old.vIn and r.vIn and abs(r.vIn-old.vIn)>1.4 then
    count(m,'entry')
    return 'rebase'
  end
  c.slope=max(abs(r.g-old.g),abs(r.b-old.b))/max(1e-9,c.value-c.base)
  -- Compare the whole downstream window and protect the next acceleration.
  if old.vIn and r.vIn then gain=gain-max(0,r.vIn-old.vIn)/max(5,old.vIn) end
  local exitLoss=r.vOut and old.vOut and r.vOut<old.vOut-.45
  if exitLoss then count(m,'exit') end
  if gain>.003 and not exitLoss then
    count(m,'win')
    return 'win'
  end
  count(m,gain<-.008 and 'slower' or 'inconclusive')
  if gain<-.008 or exitLoss or c.tries>=1 then
    -- A time loss never becomes a permanent grip or incident boundary.
    c.soft={ref=old,value=c.value,life=2}
    return 'rebase'
  end
  return 'repeat'
end
function A.report(m,add)
  local t=m.evidence or {}
  local function pair(label,x,y) add(label,(t[x] or 0)..' / '..(t[y] or 0)) end
  pair('发起 / 细化','issued','fine')
  pair('需求低 / 噪声内','lowDemand','belowNoise')
  pair('入口失配 / 出口损失','entry','exit')
  pair('变慢 / 无明确收益','slower','inconclusive')
  pair('失稳关联段 / 重试','unstable','reopened')
  pair('旧界未知 / 未执行','unknown','notSeen')
end
return A
