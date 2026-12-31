-- Engineering-only, same-course practice. Never serialize observations,
-- temporary safety state, tentative probes, whole laps or actuator traces.
local M={}
local floor=math.floor
local function sum(s)
  local n=0
  for j=1,#s do n=(131*n+s:byte(j))%2147483647 end
  return tostring(n)
end
local function shape(m)
  if m.signature075 then return m.signature075 end
  local g=m.grid
  if not g or not g.track.line or not g.track.line.id then return end
  local parts={tostring(g.track.line.id),g.track.fixedLine and 'ref' or 'plan',tostring(m.n)}
  for i=0,m.n do parts[#parts+1]=tostring(floor(g.edge[i]*100+.5)) end
  for i=0,g.track.n-1 do
    parts[#parts+1]=tostring(floor(g.track.p[i].k*100000+.5))
  end
  m.signature075=sum(table.concat(parts,','))
  return m.signature075
end
local function num(v) return ('%.17g'):format(v or 0) end
function M.encode(m)
  if not m or not shape(m) then return end
  local rows={'p1',shape(m)}
  -- An accepted group can couple a line change to one pedal. Its pedal
  -- is not independently transferable without that path.
  local coupled={}
  for _,g in pairs(m.groups or {}) do
    if g.pedal then coupled[g.pedal.i]=g.pedal end
  end
  for i=0,m.n-1 do
    local c=m.cells[i]
    local h=c.learned or {}
    local p=coupled[i]
    local hold=p and p.kind=='hold' and p.old or h.hold or 0
    local press=p and p.kind=='press' and p.old or h.press or 0
    if not c.hold and not c.watch and (c.base>1 or hold>0 or press>0 or (c.relief or 0)>0 or c.bad) then
      rows[#rows+1]=table.concat({i,num(c.base),num(c.previous),num(c.visits),
        num(hold),num(press),num(c.relief),num(c.bad)},',')
    end
  end
  local raw=table.concat(rows,'|')
  return raw..'|'..sum(raw),#rows-2
end
-- Decode into fresh cells and verify all rows before applying any of them.
function M.load(m,raw)
  if not m or type(raw)~='string' or #raw>262144 then return end
  local body,check=raw:match('^(.+)|(%d+)$')
  if not body or sum(body)~=check then return end
  local id,rest=body:match('^p1|(%d+)(.*)$')
  if not id or id~=shape(m) then return end
  local out,count={},0
  for row in rest:gmatch('|([^|]+)') do
    local a={}
    for v in row:gmatch('[^,]+') do
      local x=tonumber(v)
      if not x or not (x>=0 and x<math.huge) then return end
      a[#a+1]=x
    end
    if #a~=8 then return end
    local i,b,prev,n,h,p,r,bad=a[1],a[2],a[3],a[4],a[5],a[6],a[7],a[8]
    if not m.cells[i] or out[i] or b<1 or n~=floor(n) or (prev~=0 and (prev<1 or prev>b))
        or h>1 or p>1 or r>1 or (bad~=0 and bad<=1) then return end
    local c={base=b,value=b,visits=n,previous=prev>0 and prev or nil,
      relief=r>0 and r or nil,bad=bad>0 and bad or nil}
    if h+p>0 then c.learned={hold=h,press=p} end
    out[i],count=c,count+1
  end
  if rest~='' and (rest:sub(1,1)~='|' or rest:find('||',1,true) or rest:sub(-1)=='|') then return end
  for i,c in pairs(out) do m.cells[i]=c end
  return count
end
function M.open(m,storage,key)
  if not key or not shape(m) then return end
  local db=storage({accepted=''},'engineering075:'..key..':'..shape(m)..':')
  local n=M.load(m,db.accepted)
  return db,n or 0
end
function M.save(d,clean)
  local t=d.trials
  if not d.practiceStore or not clean or not t or (not t.budgetClosed and (not t.ready or t.disabled)) or t.paused
      or d.changed or d.mixed or d.hadRescue or d.discontinuity or d.shiftFault
      or d.tyres and (d.tyres.mode~='base' or d.tyres.review) then return end
  local raw,n=M.encode(t.practice)
  if raw and raw~=d.practiceStore.accepted then
    d.practiceStore.accepted=raw
    if d.practiceStore.accepted~=raw then return nil,'write' end
    return n
  end
end
return M
