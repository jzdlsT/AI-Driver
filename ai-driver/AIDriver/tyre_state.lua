-- Compare repeated turn responses using driver instruments. No tyre channels,
-- hidden acceleration, reference laps, controller targets or game geometry.
local T={}
local abs,min,max,floor=math.abs,math.min,math.max,math.floor
local function finite(x) return type(x)=='number' and abs(x)<math.huge end
local function begin(t)
  t.cells,t.metres,t.last,t.bad,t.prev={},0,nil,false,nil
  t.adjusted,t.trimmed=0,0
  t.audited,t.frontTime,t.rearTime,t.softTime,t.reopenTime=0,0,0,0,0
  t.gTime,t.gArea,t.bTime,t.bArea=0,0,0,0
  t.flips,t.brakeFlips,t.softened,t.brakeN,t.error,t.peak=0,0,0,0,0,nil
end
function T.new()
  local t={ref={},mode='base',weak=0,good=0,loss=0,confidence=0,matched=0,votes=0}
  begin(t)
  return t
end
function T.resetLap(t) begin(t) end

local function reversal(x,y,z)
  return (x-y)*(y-z)<0 and min(abs(x-y),abs(y-z))>=.03
end
-- Integrate the dashboard speed across gear changes but never compare
-- throttle corrections through a change of gear. Distance is approximate.
function T.sample(t,time,speed,gear,gas,brake,steer,skip)
  if not finite(time) or not finite(speed) or speed<0 or speed>600 then t.bad=true return end
  local dt=t.last and time-t.last or 0
  if dt<0 or dt>.22 then t.bad=true t.prev=nil end
  if t.last and dt>=0 and dt<.05-1e-6 then return end
  speed=floor(speed+.5)
  if t.last then t.metres=t.metres+max(0,min(.22,dt))*(t.k+speed)/7.2 end
  t.k,t.last=speed,time
  if skip or not finite(gear) or gear<1 or not finite(steer) or not finite(gas)
      or not finite(brake) or speed<35 or gas*brake>.001 then t.prev=nil return end
  local p=t.prev
  local flip=false
  if p and p.gear==gear and dt<=.105 then
    if p.g0 and time-p.since>=.25 then
      flip=reversal(p.g0,p.g,gas)
      if flip then t.flips=t.flips+1 end
      if reversal(p.b0,p.b,brake) then t.brakeFlips=t.brakeFlips+1 end
    end
    p.g0,p.b0=p.g,p.b
  else p={gear=gear,since=time} t.prev=p end
  p.g,p.b=gas,brake
  if abs(steer)<.036 or abs(steer)>.80 then return end
  local id=floor(t.metres/160)
  if id>1023 then t.bad=true return end
  local a=t.cells[id] or {n=0,k=0,s=0,u=0,g=0,b=0,f=0}
  t.cells[id]=a
  a.n,a.k,a.s,a.u=a.n+1,a.k+speed,a.s+steer,a.u+abs(steer)
  a.g,a.b,a.f=a.g+gas,a.b+brake,a.f+(flip and 1 or 0)
end

-- Require repeated support before raising a reference. A discovery lap,
-- slowdown on a straight or one bad corner cannot establish degradation.
local function compare(t)
  local n,votes,ok,loss,sites=0,0,0,0,{}
  local measurements={}
  for id,a in pairs(t.cells) do
    if a.n>=9 and abs(a.s)>.65*a.u then
      local k,u,g,b,f=a.k/a.n,a.s/a.n,a.g/a.n,a.b/a.n,a.f/a.n
      local r=t.ref[id]
      local x={k=k,u=u,g=g,b=b,f=f}
      measurements[id]=x
      if r and r.ready and u*r.u>0 and abs(u/r.u-1)<.40 and abs(b-r.b)<.18
          and abs(g-r.g)<.36 then
        n=n+1
        local diff=1-k/r.k
        -- Require extra effort or corrections in addition to lower speed.
        if diff>.035 and (f>r.f+.012 or u/r.u>1.055 or g>r.g+.06) then
          votes=votes+1
          sites[floor(id/2)]=true
          loss=loss+min(.20,diff)
        elseif diff<.021 then ok=ok+1 end
      end
    end
  end
  local spread=0
  for _ in pairs(sites) do spread=spread+1 end
  local weak=n>=4 and spread>=3 and votes>=max(3,n*.32)
  local good=n>=4 and ok>=n*.67 and votes<=1
  t.matched,t.votes=n,votes
  if weak then
    t.weak,t.good=t.weak+1,0
    t.loss=loss/votes
  elseif good then t.weak,t.good=0,t.good+1
  else t.weak,t.good=0,0 end
  t.confidence=min(1,spread/5)*min(1,t.weak/3)
  if t.mode=='base' and t.weak>=3 then t.mode='low'
  elseif t.mode=='low' and t.good>=2 then t.mode='base' t.loss=0 end
  t.review=weak and t.mode=='base' or good and t.mode=='low'
  -- Latch an advisory across ambiguous observations. Cancel it only after
  -- two comparable recovered laps, never infer a tyre change from a stop.
  t.suggest=t.mode=='low' and (t.suggest or weak and t.confidence>=.55)
  if t.mode=='base' and not weak then
    for id,x in pairs(measurements) do
      local r=t.ref[id] or {}
      local p=r.prev
      if p and abs(x.k/p.k-1)<.026 and abs(x.u/p.u-1)<.24
          and abs(x.g-p.g)<.24 and abs(x.b-p.b)<.13 then
        local v=(x.k+p.k)*.5
        if not r.ready or v>r.k then
          r.ready,r.k,r.u,r.g,r.b,r.f=true,v,(x.u+p.u)*.5,(x.g+p.g)*.5,(x.b+p.b)*.5,(x.f+p.f)*.5
        end
      end
      r.prev=x
      t.ref[id]=r
    end
  end
end
function T.cross(t,valid)
  local old=t.mode
  local usable=valid and not t.bad and t.metres>350
  if usable then compare(t)
  else
    t.good,t.weak,t.confidence,t.matched,t.votes=0,0,0,0,0
    t.review=false
  end
  t.stats={audited=t.audited,front=t.frontTime,rear=t.rearTime,soft=t.softTime,reopenTime=t.reopenTime,
      gTime=t.gTime,gArea=t.gArea,bTime=t.bTime,bArea=t.bArea,adjusted=t.adjusted,trimmed=t.trimmed,flips=t.flips,brakes=t.brakeFlips,softened=t.softened,peak=t.peak,
    err=t.brakeN>0 and t.error/t.brakeN or nil,n=t.brakeN}
  begin(t)
  return old~=t.mode,t.review,usable
end
function T.label(t)
  if t.suggest then return '建议检查轮胎' end
  if t.review then return '抓地变化 · 复核中' end
  if t.mode=='low' then return '低抓经验 · 观察中' end
  return t.matched>=4 and '常态对照' or '建立参照'
end
return T
