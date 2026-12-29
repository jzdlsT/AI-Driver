-- Display only. No input to the driver, route model, or learning archive.
-- Copy zero-based AC splits immediately: their backing arrays are reused.
local S={}
local N=1024
local floor,abs=math.floor,math.abs
local function positive(x) return type(x)=='number' and x>0 and x<86400000 end
local function count(v)
  if not v then return 0 end
  local n=#v
  if n<0 or n>64 then return 0 end
  return n
end
local function begin(a)
  a.trace={[0]=0}
  a.index,a.pos,a.time,a.delta=1,0,0,nil
  a.live,a.invalid={},false
end
function S.new()
  local a={pb={},last={},n=0}
  begin(a)
  return a
end

local function item(a,i,ms)
  local ref=a.ref and a.ref[i]
  local shade='base'
  if a.pb[i] then
    if ms<a.pb[i] then shade='purple'
    elseif ref and ms<ref then shade='green'
    else shade='yellow' end
  end
  return {ms=ms,delta=ref and ms-ref,shade=shade}
end

-- Interpolate the fastest complete lap at equal distance, without
-- extrapolating across a missing section or through a position reset.
local function trace(a,s,ms)
  a.delta=nil
  if type(s)~='number' or not (s>=0 and s<1) or not positive(ms) then return end
  if s<a.pos or ms<a.time then return end
  local x=s*N
  local k=floor(x)
  if s>a.pos and ms-a.time<=300 and s-a.pos<=.025 then
    for j=a.index,k do
      a.trace[j]=a.time+(ms-a.time)*(j/N-a.pos)/(s-a.pos)
    end
  end
  a.index,a.pos,a.time=k+1,s,ms
  local r=a.grid
  if r and r[k] and r[k+1] then
    a.delta=ms-r[k]-(r[k+1]-r[k])*(x-k)
  end
end

local function finish(a,car,valid)
  local ms=car.previousLapTimeMs
  local parts=car.lastSplits
  local n=count(parts)
  local full=valid and positive(ms)
  local sum,values=0,{}
  if n>0 and (a.n==0 or n==a.n) then
    for i=1,n do
      local v=parts[i-1]
      if not positive(v) then break end
      values[i],sum=v,sum+v
    end
  end
  -- A delayed, partially populated or cumulative list is not a split record.
  a.last={}
  local match=full and n>0 and #values==n and abs(sum-ms)<=n+2
  if match then
    a.n=n
    for i,v in ipairs(values) do
      a.last[i]=item(a,i,v)
      if not a.pb[i] or v<a.pb[i] then a.pb[i]=v end
    end
  end
  a.lastDelta=full and a.best and ms-a.best or nil
  if full and (not a.best or ms<a.best) then
    a.best,a.ref=ms,match and values or nil
    a.grid=a.trace
    a.grid[N]=ms
  end
  begin(a)
end

function S.update(a,car,started,crossed,valid,active)
  local n=count(car.bestSplits)
  if n>0 and a.n==0 then a.n=n end
  if started then begin(a) end
  if crossed then finish(a,car,valid) end
  if not active then a.delta,a.current=nil,nil return end
  a.invalid=car.isLapValid==false
  local sector=car.currentSector
  a.current=type(sector)=='number' and sector>=0 and sector<a.n and sector+1 or nil
  if a.invalid then a.delta,a.live=nil,{} return end
  if crossed then return end
  local current=car.currentSplits
  local done=math.min(count(current),(a.current or 1)-1)
  for i=1,done do
    local ms=current[i-1]
    if positive(ms) and (not a.live[i] or a.live[i].ms~=ms) then
      a.live[i]=item(a,i,ms)
    end
  end
  trace(a,car.splinePosition,car.lapTimeMs)
end

function S.view(a)
  if not a or (a.n<2 and not a.delta and not a.lastDelta) then return end
  local v={delta=a.delta or a.lastDelta,live=a.delta~=nil,invalid=a.invalid,rows={}}
  for i=1,a.n do
    local r=not a.invalid and (a.live[i] or a.last[i]) or nil
    v.rows[i]={ms=r and r.ms,delta=r and r.delta,shade=r and r.shade,
      current=i==a.current,done=a.live[i]~=nil}
  end
  return v
end
return S
