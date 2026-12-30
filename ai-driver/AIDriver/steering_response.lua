-- Shadow estimate from the steering-wheel output. No car state or route.
-- A drop in torque gain need not imply loss of grip (kerbs, assist, etc.).
local F={}
local abs,floor,sqrt=math.abs,math.floor,math.sqrt
local function finite(x) return type(x)=='number' and abs(x)<math.huge end
function F.new() return {cells={},n=0,clipped=0} end
function F.cut(m) m.last=nil m.status='idle' end

-- Compare nearby steering amplitudes only at comparable speeds, direction
-- and pedal phase. Require independent windows and report uncertainty.
local function index(kmh,s,g,b)
  local band=math.min(19,floor(abs(s)/.04))
  local phase=b>.05 and 2 or g>.5 and 1 or 0
  return floor(kmh/20)*120+phase*40+(s<0 and 20 or 0)+band,band
end
local function identify(m,id,band)
  local r=m.cells[id]
  if not r or r.n<6 then return end
  local a
  for j=1,band-1 do
    a=m.cells[id-band+j]
    if a and a.n>=6 and a.f>.025 then break end
    a=nil
  end
  if not a or r.x<=a.x+.025 then return end
  local ref=a.f*r.x/a.x
  local se=sqrt(a.var/(a.n-1)/a.n*(r.x/a.x)^2+r.var/(r.n-1)/r.n)
  local difference=ref-r.f
  return difference>2*se+.025 and 'soft' or 'supported',r.f/ref,se
end
function F.push(m,t,kmh,s,g,b,force)
  if not finite(force) or not finite(s) or not finite(kmh) or kmh<20 or kmh>600
    or abs(s)<.04 or abs(s)>1 or g*b~=0 then F.cut(m) return end
  if abs(force)>=.995 then
    F.cut(m) m.clipped=m.clipped+1 m.status='clip' return
  end
  local id,band=index(kmh,s,g,b)
  local p=m.last
  m.status='pending'
  if not p or t<=p.t or t-p.t>.22 or p.id~=id or abs(s-p.s)>.022 then
    m.last={t=t,s=s,id=id,f=force}
    return
  end
  -- Pair disjoint readings, rejecting vibration/sign reversals and spikes.
  m.last=nil
  if p.f*force<=0 or abs(force-p.f)>.20 then return end
  local y=abs((force+p.f)*.5)
  local r=m.cells[id] or {n=0,x=0,f=0,var=0}
  r.n=r.n+1
  r.x=r.x+(abs((s+p.s)*.5)-r.x)/r.n
  local delta=y-r.f
  r.f=r.f+delta/r.n
  r.var=r.var+delta*(y-r.f)
  m.cells[id]=r
  m.n=m.n+1
  local state,ratio,se=identify(m,id,band)
  m.status=state or 'pending'
  if state then m.estimate={time=t,status=state,ratio=ratio,se=se,kmh=kmh,steer=s} end
  return state,ratio,se
end
function F.encode(m)
  local keys={}
  for id in pairs(m.cells) do keys[#keys+1]=id end
  table.sort(keys)
  local parts={'wheel1',m.n}
  for _,id in ipairs(keys) do
    local r=m.cells[id]
    parts[#parts+1]=table.concat({id,r.n,r.x,r.f,r.var},',')
  end
  return table.concat(parts,'|')
end
function F.decode(raw)
  if type(raw)~='string' or #raw>180000 then return end
  local count,body=raw:match('^wheel1|(%d+)(.*)$')
  if not count then return end
  local m,length=F.new(),0
  for str in body:gmatch('|([^|]+)') do
    local a,b,c,d,e=str:match('^(%d+),(%d+),([^,]+),([^,]+),([^,]+)$')
    local id,n,x,f,var=tonumber(a),tonumber(b),tonumber(c),tonumber(d),tonumber(e)
    if not id or id<120 or id>=3720 or m.cells[id] or not finite(n) or n<1 or n>1e9
      or not finite(x) or x<.04 or x>1 or not finite(f) or f<=0 or f>=.995
      or not finite(var) or var<0 or var>n then return end
    m.cells[id]={n=n,x=x,f=f,var=var}
    m.n=m.n+n
    length=length+#str+1
  end
  if m.n==tonumber(count) and length==#body then return m end
end
return F
