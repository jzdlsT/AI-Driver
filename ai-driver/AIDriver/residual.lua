-- Shadow only. One session, no serialization, no simulator dependencies.
-- Inputs are simultaneous predictions, not the next actions or labels.
local M={}
local abs,min,max=math.abs,math.min,math.max
local function clip(x,r)
  assert(abs(x)<math.huge)
  return min(r,max(-r,x))
end
local function dot(w,x)
  local v=0
  for i=1,#x do v=v+w[i]*x[i] end
  return v
end
local function advance(w,x,g)
  for i=1,#x do w[i]=clip(w[i]+x[i]*g,4) end
end
function M.new()
  local m={linear={},hidden={},out={},n=0}
  for j=1,10 do m.linear[j]=0 end
  for i=1,12 do
    local w={}
    -- Fixed initialization, no interaction with game RNG.
    for j=1,10 do w[j]=.5*math.sin(i*37+j*13+i*j*1.73) end
    m.hidden[i],m.out[i]=w,0
  end
  return m
end
function M.cut(m)
  m.prev,m.err,m.last=nil,nil,nil
end
function M.predict(m,t,p)
  local b=p[5]
  if not b then M.cut(m) return end
  if not m.last or abs(t-m.last-100)>.1 then M.cut(m) end
  local old=m.prev or p
  local x={1,b/8,(p[1]-b)/4,(p[2]-b)/4,(p[3]-b)/4,(p[4]-b)/4,
    (b-old[5])/4,(p[3]-old[3])/4,(p[4]-old[4])/4,(m.err or 0)/3}
  for j=1,#x do x[j]=clip(x[j],2) end
  local h={}
  for i=1,12 do h[i]=2/(1+math.exp(-2*dot(m.hidden[i],x)))-1 end
  m.last,m.prev=t,p
  return {t=t,x=x,h=h,base=b,linear=b+clip(dot(m.linear,x),4),net=b+clip(dot(m.out,h),4)}
end
-- Score the immutable prediction before learning. No target is available
-- at issuance. Use the current weights for delayed gradient updates.
function M.learn(m,d,t,y)
  if not d or t-d.t<199.999 or t-d.t>200.001 or m.last~=t then return false end
  local e=clip(y-d.base,30)
  local h,x=d.h,d.x
  local rate=.025/(1+m.n/5000)^.5
  advance(m.linear,x,rate*clip(e-dot(m.linear,x),1)/(1+dot(x,x)))
  for i=1,12 do h[i]=2/(1+math.exp(-2*dot(m.hidden[i],x)))-1 end
  local g=rate*clip(e-dot(m.out,h),1)/(1+dot(h,h))
  for i=1,12 do advance(m.hidden[i],x,g*m.out[i]*(1-h[i]*h[i])) end
  advance(m.out,h,g)
  m.err,m.n=e,m.n+1
  return true
end
return M
