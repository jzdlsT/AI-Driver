-- Session-local only. Never resume control from disk or after an app reload.
local P=require('./protocol')
local Q={}
function Q.standard() return {1,2,7} end
local function standard(list)
  local ids=Q.standard()
  if #list~=#ids then return false end
  for i,v in ipairs(ids) do if list[i]~=v then return false end end
  return true
end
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
  return {standard=standard(list),count=#list,total=total,rank=rank,order=table.concat(names,' → ')}
end
function Q.new(list,lock,car,track)
  local items={}
  for n,i in ipairs(list) do items[n]=i end
  local rank=Q.summary(items).rank
  return {items=items,pos=1,lock=lock,car=car,track=track,phase='run',
    loadComparison=rank[7] and rank[8] and {} or nil,
    shortComparison=rank[11] and rank[12] and {} or nil,
    coldComparison=rank[9] and rank[10] and {} or nil,
    comparison=rank[2] and rank[7] and {} or nil}
end
-- Armed only by a successful foreground start, never persisted. A later
-- position and an anchor require a completed, archived return to the pits.
function Q.continuing(q)
  return q and q.armed and q.pos>1 and q.signature~=nil and q.x~=nil and q.z~=nil
end
function Q.condition(q,key,condition,gain,b)
  local signature=key..':'..condition..(':ffb%.5f'):format(gain or 0)
  if q.signature and q.signature~=signature then return '起始条件已变化' end
  if b.spec.paired and q.seed and b.seed~=q.seed then return 'A 快照已变化' end
  q.signature=signature
  b.loadComparison=q.loadComparison
  if b.spec.short then b.coldComparison=q.shortComparison else b.coldComparison=q.coldComparison end
  if b.spec.paired then q.seed,b.comparison=b.seed,q.comparison end
end
function Q.park(q,b,archived,lastBrake,position)
  if not archived then return '归档失败' end
  if q.phase~='run' or not b or b.result~='完成' or b.spec~=P.modes[q.items[q.pos]]
      or b.disabled or b.changed or b.wear.failed then return '测试条件异常' end
  if b.spec.id=='A' then
    if b.outcome~='已保存 #'..b.id then return b.outcome or '缺少 A 快照' end
    q.seed=tostring(b.id)
  elseif b.spec.recall then
    if not b.retention then return b.outcome or '记忆复测失败' end
  elseif b.spec.paired and not b.pair then return b.outcome or '复测失败' end
  if q.pos==#q.items then return '队列完成' end
  q.pos,q.phase,q.elapsed,q.still=q.pos+1,'parked',0,0
  -- Copy coordinates: the simulator mutates its position object in place.
  q.x,q.z,q.age=position and position.x,position and position.z,0
  q.sx,q.sz,q.stable=nil,nil,false
  q.peakSpeed,q.peakDistance=0,0
  q.releaseBrake,q.started,q.stamp,q.lastAction=lastBrake or 0,nil,nil,nil
end
-- No simulator reset. One optional menu entry, then a live, stationary,
-- pedal-neutral interval. Never accept a rolling start or drive on a timer.
function Q.step(q,dt,s)
  if q.phase~='parked' then return nil,'队列状态异常' end
  if not s.eligible or q.car~=s.car or q.track~=s.track then return nil,'场次不符' end
  if not s.pit then return nil,'车辆已离开 P 房' end
  if not (s.gas<=.04) then return nil,'油门介入' end
  if not (dt>=0 and dt<math.huge) then return nil,'时钟异常' end
  if not (s.brake>=0 and s.brake<math.huge and s.gas>=0) then return nil,'踏板信号异常' end
  -- The first sample after releasing override may still carry our last
  -- brake command. Only its decaying tail may settle. A fresh press cancels.
  local held=s.brake>.04
  if held and (q.releaseBrake<=.04 or s.brake>q.releaseBrake+.01) then
    return nil,'刹车介入'
  end
  q.releaseBrake=held and math.min(q.releaseBrake,s.brake) or 0
  -- A pit teleport can briefly report speed even after the first stop.
  -- Veto actual travel, including slow creep between stationary readings.
  if s.paused then dt=0 end
  q.age=q.age+dt
  if q.x then
    if not q.z or not s.x or not s.z then return nil,'车位已变化' end
    local travel=math.sqrt((s.x-q.x)^2+(s.z-q.z)^2)
    if not (travel<=.12) then return nil,'车位已变化' end
    q.peakDistance=math.max(q.peakDistance,travel)
    if not (s.speed and s.speed>=0 and s.speed<math.huge) then return nil,'车速信号异常' end
    q.peakSpeed=math.max(q.peakSpeed,s.speed)
  end
  if s.paused then
    -- Re-arm both the real-time sample and the stationary interval.
    -- No timeout, menu request or launch while the game is paused.
    q.stamp,q.still=nil,0
    return 'wait'
  end
  -- A teleport can report substantial speed while the pit position is
  -- unchanged. Speed vetoes launch immediately. It is not proof of travel.
  -- Require a fixed planar anchor as well as speed for the quiet interval.
  local moving=not s.stopped or (q.x and s.speed>=.05)
  if not moving and q.x then
    if not q.sx then q.sx,q.sz=s.x,s.z end
    moving=(s.x-q.sx)^2+(s.z-q.sz)^2>.01^2
  end
  if moving then
    if not q.x or q.stable or q.age>4 then return nil,'车辆移动' end
    q.sx,q.sz,q.still=nil,nil,0
    return 'settle'
  end
  if not s.focus and not Q.continuing(q) then q.still=0 return 'focus' end
  q.elapsed=q.elapsed+dt
  if q.elapsed>20 then return nil,'切换超时' end
  if s.menu then
    q.still=0
    if not q.started and q.elapsed>=1 then q.started=true return 'enter' end
    return 'wait'
  end
  if held then
    q.still=0
    if q.elapsed>3 then return nil,'刹车未释放' end
    return 'release'
  end
  if not s.ready or dt>.25 then q.still=0 return 'wait' end
  q.still=q.still+math.min(dt,.1)
  if q.still>=.75 then q.stable=true end
  if q.elapsed>=2 and q.still>=.75 then
    q.phase='run'
    return 'launch'
  end
  return 'wait'
end
return Q
