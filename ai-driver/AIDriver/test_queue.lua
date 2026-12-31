-- Session-local only. Never resume control from disk or after an app reload.
local P=require('./protocol')
local Q={}
function Q.toggle(list,i)
  if not P.modes[i] then return end
  for j,k in ipairs(list) do
    if k==i then table.remove(list,j) return end
  end
  -- Keep the requested order except for the prerequisite for B1/B2.
  if i==1 then table.insert(list,1,i) else list[#list+1]=i end
end
function Q.summary(list)
  local names,rank,total={},{},0
  for j,i in ipairs(list) do
    local s=P.modes[i]
    names[j],rank[i],total=s.id,j,total+s.laps
  end
  return {count=#list,total=total,rank=rank,order=table.concat(names,' → ')}
end
function Q.new(list,lock,car,track)
  local items={}
  for n,i in ipairs(list) do items[n]=i end
  return {items=items,pos=1,lock=lock,car=car,track=track,phase='run'}
end
function Q.condition(q,key,condition,gain,b)
  local signature=key..':'..condition..(':ffb%.5f'):format(gain or 0)
  if q.signature and q.signature~=signature then return '起始条件已变化' end
  if b.spec.paired and q.seed and b.seed~=q.seed then return 'A 快照已变化' end
  q.signature=signature
  if b.spec.paired then q.seed=b.seed end
end
function Q.park(q,b,archived)
  if not archived then return '归档失败' end
  if q.phase~='run' or not b or b.result~='完成' or b.spec~=P.modes[q.items[q.pos]]
      or b.disabled or b.changed or b.wear.failed then return '测试条件异常' end
  if b.spec.id=='A' then
    if b.outcome~='已保存 #'..b.id then return b.outcome or '缺少 A 快照' end
    q.seed=tostring(b.id)
  elseif b.spec.paired and not b.pair then return b.outcome or '复测失败' end
  if q.pos==#q.items then return '队列完成' end
  q.pos,q.phase,q.elapsed,q.still=q.pos+1,'parked',0,0
end
function Q.session(q,restarted)
  if q.phase~='restart' or restarted~=true then return '场次已切换' end
  q.phase,q.elapsed,q.still='ready',0,0
end
-- Return a one-shot intent only. The adapter owns all simulator calls.
function Q.step(q,dt,s)
  if not s.eligible or q.car~=s.car or q.track~=s.track then return nil,'场次不符' end
  if not s.focus then q.still=0 return 'focus' end
  if dt<0 then return nil,'时钟异常' end
  q.elapsed=q.elapsed+dt
  if q.elapsed>20 then return nil,'切换超时' end
  if q.phase=='restart' then return 'wait' end
  if not s.stopped or s.input then return nil,'车辆或踏板变化' end
  if q.phase=='parked' then
    if s.paused and not s.menu then return 'wait' end
    if not s.pit then return nil,'未确认回房' end
    if q.elapsed>=2 then
      q.phase,q.elapsed='restart',0
      return 'restart'
    end
    return 'wait'
  end
  if q.phase~='ready' then return nil,'队列状态异常' end
  if not s.pit or not s.fresh then q.still=0 return 'wait' end
  if s.menu then
    q.still=0
    if not q.started and q.elapsed>=.5 then q.started=true return 'enter' end
    return 'wait'
  end
  if not s.ready then q.still=0 return 'wait' end
  q.still=q.still+math.min(dt,.1)
  if q.still>=.55 then
    q.phase,q.started='run',nil
    return 'launch'
  end
  return 'wait'
end
return Q
