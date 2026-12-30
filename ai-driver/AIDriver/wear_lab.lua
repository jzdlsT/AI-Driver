-- Standalone offline benchmark fixture. No wheel state is passed to the learner.
local W={}
local function finite(x) return type(x)=='number' and x>=0 and x<math.huge end
local function canWrite(api)
  if not api or type(api.allowed)~='function' or type(api.setTyresVirtualKM)~='function' then return false end
  local ok,allowed=pcall(api.allowed)
  return ok and allowed==true
end
local function read(car,km)
  for i=0,3 do
    local w=car.wheels and car.wheels[i]
    if not w or not finite(w.tyreVirtualKM) then return false end
    km[i]=w.tyreVirtualKM
  end
  return true
end
function W.describe(sim,car,api)
  local rate=sim.tyreConsumptionRate
  if not finite(rate) then return '未知',false end
  if rate==0 then return '原生关闭',false end
  return ('%.2g×'):format(rate),canWrite(api) and read(car,{})
end
function W.begin(sim,car,api,requested)
  local label,can=W.describe(sim,car,api)
  local w={rate=sim.tyreConsumptionRate,label=label,active=false,km={},now={},count=0}
  if requested and w.rate~=0 then
    if not can or sim.isOnlineRace or sim.carsCount~=1 or sim.isReplayActive or not sim.isLive then
      return nil,'无法锁定磨损'
    end
    if not read(car,w.km) then return nil,'胎况不可读' end
    for i=0,3 do
      if w.km[i]>.05 then return nil,'请用新胎启动' end
    end
    w.active,w.label=true,'锁里程 · '..label
  end
  return w
end

-- Maintain the starting wear distance. No refill, temperature, grip or
-- session-rate writes. Never restore a previous tyre set after a change.
function W.step(w,sim,car,api,dt)
  if sim.tyreConsumptionRate~=w.rate then return false end
  if not w.active then return true end
  if sim.isOnlineRace or sim.carsCount~=1 or sim.isReplayActive or not sim.isLive
      or sim.isPaused or not canWrite(api) or not read(car,w.now) then return false end
  local drifting=false
  for i=0,3 do
    if w.now[i]+.001<w.km[i] then return false end
    if w.now[i]-w.km[i]>.05 then drifting=true end
  end
  w.drift=drifting and (w.drift or 0)+dt or 0
  if w.drift>.5 then return false end
  for i=0,3 do
    if w.now[i]>w.km[i]+.001 then
      local ok,res=pcall(api.setTyresVirtualKM,0,i,w.km[i])
      if not ok or res==false then return false end
      w.count=w.count+1
    end
  end
  return true
end
return W
