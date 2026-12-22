-- Offline teacher only. No SDK dependency, commands, lap replay or absolute waypoints.
local M={N=12}
local function bounded(x,a,b) return type(x)=='number' and x>=a and x<=b end
local function section(s) return 1+math.floor((s%1)*M.N) end

function M.key(car,layout,length,tyre,wet)
  if not car or not layout or not tyre or tyre=='' or wet==nil then return nil end
  return ('teacher1:%s:%s:%d:%s:%s:'):format(car,layout,math.floor(length+.5),tyre,wet and 'wet' or 'dry')
end

function M.new()
  local m={count=0,risk={},laps={}}
  for i=1,M.N do m.risk[i]=0 end
  return m
end
-- Promote the fastest supported *actual* lap. Two performances at least
-- this fast, with a third nearby, in a recent comparable practice window.
local function support(m,b)
  local fast,near=0,0
  for _,r in ipairs(m.laps) do
    local delta=r.ms/b.ms-1
    if math.abs(r.temp-b.temp)<=8 and math.abs(r.grip-b.grip)<=.03
      and math.abs(delta)<=.03 and math.abs(r.pace-b.pace)<=.075 then
      near=near+1
      if delta<=0 and delta>=-.015 then fast=fast+1 end
    end
  end
  return fast,near
end
function M.baseline(m) return m and m.ref end
function M.phase(m)
  if not m or not m.ref then return 'collecting' end
  local n=#m.laps
  if n<5 then return 'building' end
  local lo,hi,slope=math.huge,0,0
  for j=-2,2 do
    local r=m.laps[n-2+j]
    if math.abs(r.ms/m.ref.ms-1)>.015 then return 'building' end
    lo,hi,slope=math.min(lo,r.ms),math.max(hi,r.ms),slope+j*r.ms/10
  end
  return hi/lo<=1.008 and math.abs(slope)/lo<=.001 and 'steady' or 'building'
end
function M.encode(m)
  local t={m.count}
  for i=1,M.N do t[#t+1]=m.risk[i] end
  for _,r in ipairs(m.laps) do
    t[#t+1],t[#t+2],t[#t+3],t[#t+4]=r.ms,r.pace,r.temp,r.grip
  end
  local r=m.ref
  if r then t[#t+1],t[#t+2],t[#t+3],t[#t+4]=r.ms,r.pace,r.temp,r.grip end
  return table.concat(t,',')
end
-- The legacy profile retains its original range. New training data lives
-- in a separate namespace. Reject non-finite and malformed records.
local function validPace(x,adaptive)
  -- Reject corrupt values whose precision cannot resolve a search step.
  return bounded(x,.78,adaptive and math.huge or 1.28) and x+.0001>x
end
function M.decode(s,adaptive)
  if type(s)~='string' or #s>1200 then return nil end
  local t={}
  for v in (s..','):gmatch('([^,]*),') do
    if not tonumber(v) then return nil end
    t[#t+1]=tonumber(v)
  end
  if not bounded(t[1],1,1000) or t[1]%1~=0 then return nil end
  local size=1+M.N+4*math.min(t[1],9)
  if #t~=size and not (t[1]>=3 and #t==size+4) then return nil end
  local m=M.new()
  m.count=t[1]
  for i=1,M.N do
    if not bounded(t[i+1],0,1) then return nil end
    m.risk[i]=t[i+1]
  end
  for i=M.N+2,#t,4 do
    if not bounded(t[i],1000,3600000) or not validPace(t[i+1],adaptive)
      or not bounded(t[i+2],-60,100) or not bounded(t[i+3],.35,1.1) then return nil end
    local r={ms=t[i],pace=t[i+1],temp=t[i+2],grip=t[i+3]}
    if i>size then m.ref=r else m.laps[#m.laps+1]=r end
  end
  return m
end
function M.initial(m,temp,grip)
  local b=M.baseline(m)
  if not b or not bounded(temp,-60,100) or not bounded(grip,.35,1.1) then return .92 end
  local similarity=math.max(0,1-math.abs(temp-b.temp)/20-math.abs(grip-b.grip)/.08)
  local fast,near=support(m,b)
  local weight=similarity*fast/(fast+2)*math.min(1,near/3)
  return math.min(1.03,.92+weight*(b.pace-.92))
end
function M.observe(lap,s,err,slip)
  local i=section(s)
  lap[i]=math.max(lap[i] or 0,math.min(1,math.max(math.abs(err)-.8,(slip-1)*2)))
end
function M.learn(m,lap,pace,temp,grip,clean,ms,adaptive)
  if not clean or not bounded(ms,1000,3600000) or not bounded(temp,-60,100) or not bounded(grip,.35,1.1)
    or not validPace(pace,adaptive) then return false end
  for i=1,M.N do if not bounded(lap[i],0,1) then return false end end
  local w=1/math.min(6,m.count+1)
  for i=1,M.N do m.risk[i]=m.risk[i]+w*(lap[i]-m.risk[i]) end
  m.laps[#m.laps+1]={ms=ms,pace=pace,temp=temp,grip=grip}
  if #m.laps>9 then table.remove(m.laps,1) end
  m.count=math.min(1000,m.count+1)
  for _,r in ipairs(m.laps) do
    local fast,near=support(m,r)
    if fast>=2 and near>=3 and (not m.ref or r.ms<m.ref.ms) then m.ref=r end
  end
  return true
end
return M
