-- Bounded cross-circuit evidence. No simulator, map name, progress or
-- pedal sequence in the bank. One vote per feature per accepted lap.
local T={}
local min,max,abs,floor=math.min,math.max,math.abs,math.floor
local function clamp(x,a,b) return max(a,min(b,x)) end

function T.key(id,tyre,wet,manual,tc,absMode,policy)
  if not id or not tyre or tyre=='' or wet==nil or not tc or not absMode then return end
  return table.concat({'transfer1',policy,id,tyre,wet and 'wet' or 'dry',
    manual and 'MT' or 'AT',tc,absMode,''},':')
end
function T.decode(s)
  local bank={}
  if type(s)~='string' or #s>6000 then return bank end
  for key,n,mean,dev in s:gmatch('([CE]%d+),(%d+),([%d.]+),([%d.]+);') do
    n,mean,dev=tonumber(n),tonumber(mean),tonumber(dev)
    if #key<=6 and n and n>=1 and n<=32 and mean and mean>=0
      and mean<=(key:sub(1,1)=='E' and 2 or 17) and dev and dev<=17 then
      bank[key]={n=n,mean=mean,dev=dev}
    end
  end
  return bank
end
function T.encode(bank)
  local rows={}
  for key,r in pairs(bank) do
    rows[#rows+1]=('%s,%d,%.4f,%.4f;'):format(key,r.n,r.mean,r.dev)
  end
  table.sort(rows)
  return table.concat(rows)
end

-- Curvature magnitude, heading change over a local arc, gradient and
-- opposite-direction exit. Mirrored turns share a bucket.
function T.shape(t,i)
  local p=t.p[i]
  if p.turn<.002 then return end
  local turn,reverse=0,0
  local radius=1/p.turn
  local r=radius<28 and 1 or radius<50 and 2 or radius<90 and 3 or radius<160 and 4 or 5
  local slope=p.slope<-.025 and 1 or p.slope>.025 and 3 or 2
  for j=-floor(45/t.step),floor(55/t.step) do
    local a=t.p[(i+j)%t.n]
    if a.k*p.k>=0 then turn=turn+a.turn*a.ds
    elseif j>0 then reverse=reverse+a.turn*a.ds end
  end
  local arc=turn<.6 and 1 or turn<1.45 and 2 or turn<2.3 and 3 or 4
  return 'C'..r..arc..slope..(reverse>.3 and 1 or 0)
end

local function engineKey(c)
  if not c.disconnected and c.gear and c.gear>0 and c.gear<=12 and c.rpm
    and c.limiter and c.limiter>1100 and c.rpm>1100 then
    return 'E'..c.gear..clamp(floor(4*c.rpm/c.limiter),0,3)
  end
end
local function add(d,key,value,dt)
  d.evidence=d.evidence or {}
  local q=d.evidence[key] or {time=0,sum=0}
  q.time,q.sum=q.time+dt,q.sum+value*dt
  d.evidence[key]=q
end
function T.observe(d,c,p,dt)
  if d.t.freeze or not d.t.bank or not d.lastCross or d.dirty or d.mixed or c.out~=0
    or c.pit or d.finishing or dt>.06 or c.v<9 or abs(d.error)>1.25 or c.slip>1.12
    or c.spin>.11 or (c.lockSlip or 0)>.11 or c.assisted or c.grip<.7 then
    d.coasting=nil return
  end
  if p.shape and d.lat>3 and abs(d.lat-c.v*c.v*p.turn)<1.5 then
    add(d,p.shape,d.lat/c.grip,dt)
  end
  local k=engineKey(c)
  if not k or d.lat>1 or abs(p.slope)>.018 or d.gas>.01 or d.brake>.01
    or (c.actualGas or 1)>.015 or (c.actualBrake or 1)>.015 then
    d.coasting=nil return
  end
  local w=d.coasting
  if not w or w.key~=k then d.coasting={key=k,v=c.v,t=0,loss=0} return end
  w.t=w.t+dt
  w.loss=w.loss+(.18+.00038*c.v*c.v+9.81*p.slope)*dt
  if w.t>=.22 then
    local drag=(w.v-c.v-w.loss)/w.t
    if drag>=0 and drag<=2 then add(d,k,drag,w.t) end
    d.coasting=nil
  end
end

function T.merge(bank,lap)
  local count=0
  for k,q in pairs(lap or {}) do
    if q.time>=.2 then
      local value=q.sum/q.time
      local r=bank[k] or {n=0,mean=value,dev=0}
      r.n=min(32,r.n+1)
      local delta=value-r.mean
      r.dev=r.dev+(abs(delta)-r.dev)/min(6,r.n)
      r.mean=r.mean+delta/min(6,r.n)
      bank[k]=r
      count=count+1
    end
  end
  return count
end

function T.engine(bank,c,prior)
  local r=bank and bank[engineKey(c)]
  if not r or r.n<3 or r.dev>.3 then return prior end
  return prior+clamp(r.mean-prior,-.45,.45)*min(.75,r.n/10)
end
function T.factor(bank,shape,base)
  local r=bank and bank[shape]
  if not r or r.n<3 or r.dev>.85 then return 1 end
  -- Clean achieved load is a lower bound, never an inferred peak grip.
  -- A slow lap provides no reason to permanently slow down.
  return 1+clamp((r.mean-r.dev)/base-1,0,.06)*min(1,r.n/8)
end
return T
