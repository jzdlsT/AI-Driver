-- Evidence for a whole linked section. All distances follow the reference
-- course. Raw samples and observations never enter the instrument model.
local Course=require('./course')
local G={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt

function G.locked(m,i)
  return m.route and m.route.lock[i%m.n]
end

-- Store only which shapes merit another test. A new stint has no votes.
local function save(m)
  if not m.book then return end
  local parts={}
  for _,g in ipairs(m.groups) do
    if g.hint then parts[#parts+1]=('%d,%d,%d;'):format(g.first,g.last,g.hint) end
  end
  if #parts<=256 then m.book.groups=table.concat(parts) end
end
local function init(m)
  local groups=Course.discover(m)
  m.survey=nil
  if not groups then return end
  m.groups=groups
  local raw=m.book and m.book.groups
  for _,g in ipairs(groups) do
    if type(raw)=='string' then
      for i,j,h in raw:gmatch('(%d+),(%d+),(%d+);') do
        h=tonumber(h)
        if tonumber(i)==g.first and tonumber(j)==g.last and h>=1 and h<=4 then g.hint=h end
      end
    end
    m.log(('group id=%d from=%.1f span=%.1f turns=%d wrap=%s hint=%d'):format(
      g.id,g.start,g.span,#g.anchors,tostring(g.wrap),g.hint or 0))
  end
  m.log(('course groups=%d detail=%d'):format(#groups,m.n))
end

-- Smooth coupled offsets. Each lobe has zero slope and curvature at its
-- ends. The two signs and two modes are alternatives, not labelled apexes.
local function proposal(path,s)
  local x=(s-path.group.start)%path.len
  local y=0
  if x>=path.group.span then return 0,0 end
  for _,q in ipairs(path.knots) do
    local u=(x-q.x)/q.r
    if abs(u)<1 then
      local w=1-u*u
      y=y+q.h*w*w*w
    end
  end
  return y
end

-- Non-negative cubic B-spline basis. Bound each control point over its
-- entire support, so a tight edge does not shrink every other corner.
local function trajectory(path,s)
  local x=(s-path.group.start)%path.len
  if x>=path.group.span then return 0,0 end
  local h=path.spacing
  local i=math.floor(x/h)
  local u=x/h-i
  local p=path.coeff
  local a,b,c,d=p[i-1] or 0,p[i] or 0,p[i+1] or 0,p[i+2] or 0
  local y=(a*(1-u)^3+b*(4-6*u*u+3*u^3)+c*(1+3*u+3*u*u-3*u^3)+d*u^3)/6
  return y,((a-2*b+c)*(1-u)+(b-2*c+d)*u)/(h*h)
end

function G.shape(m,s,baseline,ahead)
  local z=not baseline and m.route
  if z and z.phase==2 and (not z.group.wrap or (s%m.grid.len>=z.group.start or ahead==true) == (not z.tail))
      and (s-z.group.start)%m.grid.len<z.group.span then
    return trajectory(z.path,s)
  end
  local path=m.paths[math.floor(Course.x(m,s))]
  if path then return trajectory(path,s) end
  return 0,0
end

local function makePath(m,g,variant)
  local grid=m.grid
  local t,L=grid.track,grid.len
  local path={len=L,knots={},group=g,variant=variant}
  local sign=variant%2==1 and 1 or -1
  local function at(i) return grid.edge[i%m.n]+math.floor(i/m.n)*L-g.start end
  local function add(x,r,h)
    r=min(r,x,g.span-x)
    if r>15 then path.knots[#path.knots+1]={x=x,r=r,h=h} end
  end
  for j,a in ipairs(g.anchors) do
    local lo,hi=at(a.first),at(a.last+1)
    local pivot=(at(a.peak)+at(a.peak+1))*.5
    local width=hi-lo
    local arm=min(85,max(32,width*.38))
    local d=sign*a.sign
    if variant<=2 then
      add(lo+width*.24,arm*1.4,d)
      add(lo+width*.76,arm*1.4,-d)
    else
      add(pivot,arm*1.55,d*(j==#g.anchors and 1 or -.7))
      add(hi+arm*.32,arm,-d*.63)
    end
  end
  -- Measured braking authority is evidence about correcting a bad entry,
  -- not a lateral-grip limit. Freeze the amplitude throughout both trials.
  local step=g.step or .55*sqrt(min(1,(m.support or .5)/.5))
  path.step=step
  local count=max(10,math.ceil(g.span/21))
  local h=g.span/count
  path.spacing,path.coeff=h,{}
  local maxY=0
  for i=2,count-2 do
    local x=g.start+i*h
    local lo,hi=-math.huge,math.huge
    for j=math.floor((x-2*h)/grid.step),math.ceil((x+2*h)/grid.step) do
      local p=t.p[j%t.n]
      lo,hi=max(lo,p.freeLo),min(hi,p.freeHi)
    end
    local y=proposal(path,x)*step
    path.coeff[i]=max(min(0,lo),min(max(0,hi),y))
  end
  for i=0,count*2 do maxY=max(maxY,abs(trajectory(path,g.start+i*h*.5))) end
  if maxY<.08 then return end
  return path
end
G.makePath=makePath

local function clear(m,g)
  for i=g.first,g.last do m.paths[i%m.n]=nil end
  if g.pedal then
    local c=m.cells[g.pedal.i]
    if c.learned then c.learned[g.pedal.kind]=g.pedal.old end
    g.pedal=nil
  end
end

function G.cancel(m,i)
  if m.route and (not i or G.locked(m,i)) then
    m.log(('group id=%d result=interrupted'):format(m.route.i))
    if i and m.route.phase==2 then
      m.route.group.step=m.route.path.step*.65
    end
    m.route=nil
  end
  if i and m.paths[i] then
    local g=m.paths[i].group
    clear(m,g)
    g.hint,g.accepted=nil,nil
    save(m)
  end
end

-- Record the realized lateral motion against the exact shape requested,
-- including sign reversals. Keep the actuator and observed path separate.
function G.observe(m,a,f)
  if a.prevTurn then
    a.turnTV=a.turnTV+abs(f.steer-a.prevTurn)
    a.gasTV=a.gasTV+abs(f.gas-a.prevGas)
  else a.turnTV,a.gasTV=0,0 end
  a.prevTurn,a.prevGas=f.steer,f.gas
  local z=m.route
  if not z then return end
  local y=trajectory(z.path,f.distance)
  if abs(y)<.01 then return end
  a.dot=(a.dot or 0)+y*(f.offset or 0)
  a.cmdDot=(a.cmdDot or 0)+y*(f.lineOffset or 0)
  a.norm=(a.norm or 0)+y*y
end

local function measure(m,z)
  local g=z.group
  local r={time=0,turn=0,gas=0,dot=0,cmd=0,norm=0}
  for j=g.first,g.last do
    local rows=m.rows
    if g.wrap and j<m.n then rows=z.tail end
    local a=rows and rows[j%m.n]
    if not a or a.badLine or a.n<3 or not a.start or not a.finish or a.finish<=a.start
        or not a.vIn or not a.vOut or not a.first or not a.last then return end
    if j==g.first then r.v,r.entry,r.angle=a.vIn,a.first,a.angle or 0 end
    if j==g.first then r.start=a.start end
    r.time=a.finish-r.start
    r.turn,r.gas=r.turn+(a.turnTV or 0),r.gas+(a.gasTV or 0)
    r.dot,r.cmd,r.norm=r.dot+(a.dot or 0),r.cmd+(a.cmdDot or 0),r.norm+(a.norm or 0)
    if z.pedal and j%m.n==z.pedal.i then
      r.pedal=(z.pedal.kind=='hold' and a.g or a.b)/a.n
    end
    r.exit,r.at=a.vOut,a.last
  end
  if r.norm<.01 or r.time<=0 then return end
  r.dot,r.cmd=r.dot/r.norm,r.cmd/r.norm
  return r
end
local function match(a,b)
  return abs(a.v-b.v)<1.4 and abs(a.entry-b.entry)<.55 and abs(a.angle-b.angle)<.055
end
local function evaluate(z,c)
  local a,b=z.a,z.b
  if not match(a,b) or not match(c,b) or abs(a.time-c.time)>.02*a.time then return 'unmatched' end
  if b.dot-(a.dot+c.dot)*.5<.18 or b.cmd-(a.cmd+c.cmd)*.5<.12 then return 'unobserved' end
  if z.pedal and (not b.used or b.pedal-(a.pedal+c.pedal)*.5<.004) then return 'unobserved' end
  local gain=(a.time+c.time)*.5-b.time
  local entry=max(0,b.v-(a.v+c.v)*.5)*a.time/max(5,a.v)
  local margin=max(.015,abs(a.time-c.time)*.5)
  local dv=b.exit-(a.exit+c.exit)*.5
  local ok=gain>margin+entry and dv>=-.4 and abs(b.at-(a.at+c.at)*.5)<.75
  return ok and 'win' or 'hold',gain,dv,margin
end
G.evaluate=evaluate

-- A shared reference is A-B-A-B-A. One failed or noisy intervention
-- cannot veto a path. An unobserved intervention casts no vote.
local function score(m,z,r)
  local g=z.group
  local result,gain,dv,noise=evaluate(z,r)
  if gain then
    z.count=z.count+1
    z.gain=z.gain+gain
    if result=='win' then z.wins=z.wins+1 end
  end
  m.log(('group id=%d shape=%d pair=%s result=%s n=%d wins=%d gain=%.4f exit=%.2f noise=%.4f turnTV=%.3f gasTV=%.3f'):format(
    g.id,z.path.variant,z.pedal and z.pedal.kind or '-',result,z.count,z.wins,gain or 0,dv or 0,noise or 0,z.b.turn,z.b.gas))
  if z.count>=2 and z.wins==z.count then
    for j=g.first,g.last do m.paths[j%m.n]=z.path end
    if z.pedal then
      local p=z.pedal
      local c=m.cells[p.i]
      c.learned=c.learned or {}
      c.learned[p.kind]=p.old+p.step
      g.pedal=p
    end
    g.hint,g.accepted=z.path.variant,true
    m.log(('group id=%d adopted=%d net=%.4f'):format(g.id,g.hint,z.gain/z.count))
    save(m)
    return true
  end
  if z.count>=2 or z.tries>=3 then
    -- Retain uncertain shapes for another pass with the pedals co-adapted.
    if z.count>0 and not z.pedal then g.recheck=z.path.variant end
    g.next=z.path.variant%4+1
    if z.count>0 then
      if z.pedal then g.step=z.path.step*.83 end
      if g.hint==z.path.variant then g.hint=nil save(m) end
    end
    return true
  end
end

local function choosePedal(m,g)
  for j=g.last,g.first,-1 do
    local i=j%m.n
    local a,c=m.rows[i],m.cells[i]
    local kind
    if (a.lifts or 0)>=3 then kind='hold'
    elseif (a.press or 0)>=3 and (m.support or 0)>.32 then kind='press' end
    if kind then
      local old=c.learned and c.learned[kind] or 0
      if old<.96 then return {kind=kind,i=i,step=min(.2,1-old),old=old} end
    end
  end
end
function G.probe(m,i,kind)
  local z=m.route
  if z and z.phase==2 and z.pedal and z.pedal.kind==kind and z.pedal.i==i
      and (not z.group.wrap or (i>=z.group.first)==(not z.tail)) then return z.pedal end
end

local function schedule(m,remaining)
  local best,chosen=0,nil
  for _,g in ipairs(m.groups) do
    -- Leave enough laps for both interventions and the true next-lap exit.
    local need=g.wrap and 10 or 5
    if not g.accepted and g.priority and (not remaining or remaining>=need) then
      local lock,fresh={},0
      local ok=true
      for j=g.first-1,g.last+1 do
        local i=j%m.n
        local c,a=m.cells[i],m.rows[i]
        if c.hold or c.watch or not a or a.badLine or (m.lift and i>=m.lift.i-1 and i<=m.lift.i+3) then ok=false break end
        if c.confirm and c.pending then ok=false break end
        if c.fresh then fresh=fresh+1 end
        lock[i]=true
      end
      local rank=(g.priority+.35+min(2,g.age*.07)+(g.hint and .2 or 0))/(1+g.visits+.32*fresh)
      -- Let a productive local search finish before locking the whole group.
      if ok and (fresh==0 or g.age>=8) and rank>best then
        local pair=g.recheck and choosePedal(m,g)
        local id=pair and g.recheck or g.next or g.hint or 1+g.visits%4
        for k=0,3 do
          local path=makePath(m,g,1+(id+k-1)%4)
          if path then
            chosen={i=g.id,group=g,lock=lock,path=path,phase=1,wins=0,count=0,tries=0,gain=0,
              pedal=k==0 and pair or nil}
            best=rank
            break
          end
        end
      end
    end
  end
  if not chosen then return end
  local g=chosen.group
  g.visits,g.age=g.visits+1,0
  if chosen.pedal then g.recheck=nil end
  m.route=chosen
  for i in pairs(chosen.lock) do
    local c=m.cells[i]
    c.value,c.pending,c.ref,c.used,c.probe,c.wait=c.base,nil,nil,nil,nil,nil
  end
  m.log(('group reference=%d shape=%d from=%.1f span=%.1f pair=%s'):format(
    g.id,chosen.path.variant,g.start,g.span,chosen.pedal and chosen.pedal.kind or '-'))
end

function G.cross(m,remaining,partial)
  if partial then G.cancel(m) return end
  m.round=(m.round or 0)+1
  if not m.groups and Course.survey(m) then init(m) end
  if not m.groups then return end
  Course.review(m)
  local z=m.route
  if z then
    if z.group.wrap and not z.tail then z.tail=m.rows return end
    local r=measure(m,z)
    z.tail=nil
    if not r then G.cancel(m) return end
    if z.phase==1 then z.a,z.phase=r,2 return end
    if z.phase==2 then
      r.used=z.pedal and z.pedal.used
      if z.pedal then z.pedal.used=nil end
      z.b,z.phase=r,3
      return
    end
    z.tries=z.tries+1
    if not score(m,z,r) and (not remaining or remaining>=(z.group.wrap and 4 or 2)) then
      z.a,z.phase,z.b=r,2,nil
      return
    end
    m.route=nil
  end
  if m.round>=5 then schedule(m,remaining) end
end
return G
