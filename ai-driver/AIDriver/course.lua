-- A course is periodic. Geometry determines resolution, a settled pass
-- determines whether two turns leave enough time to reset between them.
-- No game API, track names, split markers or demo laps.
local C={}
local abs,min,max,floor=math.abs,math.min,math.max,math.floor

function C.build(t)
  local L,n=t.length,t.n
  local mass={[0]=0}
  local total=0
  for i=0,n-1 do
    -- More detail where the car has to change heading.
    local k=abs(t.p[i].k)
    total=total+L/n*(1/86+min(.022,1.3*k))
    mass[i+1]=total
  end
  local count=max(8,floor(total+.5))
  local edge,index={[0]=0},{}
  local j=0
  for i=1,count do
    local target=total*i/count
    while j<n-1 and mass[j+1]<target do j=j+1 end
    edge[i]=(j+(target-mass[j])/(mass[j+1]-mass[j]))*L/n
  end
  edge[count]=L
  local g={edge=edge,n=count,len=L,index=index,step=L/n,track=t}
  local i=0
  for k=0,n-1 do
    while i<count-1 and k*g.step>=edge[i+1] do i=i+1 end
    index[k]=i
  end
  return g
end

-- Cyclic phase coordinate. Zero and n denote the same physical point.
function C.x(m,s)
  local g=m.grid
  if not g then return s/m.width end
  local p=s%g.len
  local i=g.index[floor(p/g.step)] or g.n-1
  if p>=g.edge[i+1] then i=(i+1)%g.n end
  return i+(p-g.edge[i])/(g.edge[i+1]-g.edge[i])
end
function C.back(m,i,d)
  if not m.grid then return math.ceil(d/m.width) end
  local e,n=m.grid.edge,m.n
  local steps=0
  while d>0 and steps<n do
    i=(i-1)%n
    d=d-(e[i+1]-e[i])
    steps=steps+1
  end
  return steps
end

-- A braking approach belongs to the next complex. Assess the previous
-- exit along the acceleration zone, ending at this fixed common gate.
function C.observe(a,f)
  local free=f.observedGas>.72 and f.observedBrake<.025 and abs(f.steer)<.06
  local x=f.distance
  if free then
    a.run=a.run or x
    a.since=a.since or f.time
    a.duration=max(a.duration or 0,f.time-a.since)
    a.longest=max(a.longest or 0,x-a.run)
    if not a.blocked then a.prefix=f.time-a.since end
    a.suffix=f.time-a.since
  else
    a.blocked,a.run,a.since,a.suffix=true,nil,nil,0
  end
end
function C.survey(m)
  local rows=m.survey or {}
  local gaps,ready={},0
  for i=0,m.n-1 do
    local a=m.rows[i]
    -- A transient merge cannot vote for a straight or invalidate the rest.
    local p=rows[i] or {n=0,g=0,b=0,brake=0,steer=0,vIn=0,vOut=0}
    rows[i]=p
    if p.n<3 and a and a.n>=3 and a.vIn and a.vOut and not a.badLine then
      for _,k in ipairs({'g','b','brake','steer'}) do
        p[k]=p[k]+a[k]/a.n
      end
      for _,k in ipairs({'longest','prefix','suffix','duration'}) do
        p[k]=((p[k] or 0)*p.n+(a[k] or 0))/(p.n+1)
      end
      p.n=p.n+1
      p.vIn=p.vIn+(a.vIn-p.vIn)/p.n
      p.vOut=p.vOut+(a.vOut-p.vOut)/p.n
    end
    if p.n>=3 then ready=ready+1
    else
      local why=not a and 'absent' or a.badLine and 'merge' or a.n<3 and 'short' or 'speed'
      gaps[#gaps+1]=('%d:%d:%s'):format(i,p.n,why)
    end
  end
  -- Freeze each cell at three clean passes. New observations can fill
  -- holes but cannot move the gates of an ongoing A-B-A comparison.
  m.survey=rows
  m.coverChanged=m.covered~=ready
  m.covered=ready
  if m.log then
    m.log(('survey ready=%d/%d missing=%d cells=%s'):format(ready,m.n,#gaps,table.concat(gaps,',',1,min(10,#gaps))))
  end
  if ready==m.n then return true end
end
function C.discover(m,partial)
  local g,n=m.grid,m.n
  local e,t=g.edge,g.track
  local phases,loaded={},{}
  for i=0,n-1 do
    local a=(m.survey or m.rows)[i]
    if not a or not a.vIn or not a.vOut or a.n<3 then
      if not partial then return end
      phases[i]={gap=true}
    else
      local mean=(a.vIn+a.vOut)*.5
      local arc,signed=0,0
      for j=math.ceil(e[i]/g.step),math.ceil(e[i+1]/g.step)-1 do
        local k=t.p[j%t.n].k
        arc=arc+abs(k)*g.step
        signed=signed+k*g.step
      end
      local load=arc*mean*mean/(e[i+1]-e[i])
      -- A car can accelerate on a shallow arc. Use the measured unloading
      -- rather than treating every non-zero reference curvature as a corner.
      local free=a.g/a.n>.72 and a.b/a.n<.025 and a.steer/a.n<.06
        and (a.longest or 0)>.55*(e[i+1]-e[i])
      -- A straight upshift may interrupt drive briefly without starting a new
      -- steering manoeuvre. Only bridge it in a nearly straight, powered cell.
      local aligned=free and arc<.04 and a.steer/a.n<.015 and a.g/a.n>.9 and a.b/a.n<.01
      local elapsed=(e[i+1]-e[i])/max(5,mean)
      local bend=not free and arc>.055 and (load>2 or a.steer/a.n>.035)
      phases[i]={bend=bend,dir=signed>=0 and 1 or -1,load=load,
        seconds=aligned and elapsed or a.duration or 0,brake=a.brake/a.n>.045,
        prefix=aligned and elapsed or a.prefix or 0,suffix=aligned and elapsed or a.suffix or 0,
        continuous=aligned or ((a.longest or 0)>.9*(e[i+1]-e[i]) and (a.prefix or 0)>0 and (a.suffix or 0)>0)}
      if bend then loaded[#loaded+1]=i end
    end
  end
  if #loaded==0 then return {} end
  local cuts={}
  for j,from in ipairs(loaded) do
    local to=loaded[j%#loaded+1]
    if to<=from then to=to+n end
    -- Both bends and the whole separating straight must be known.
    local known=true
    for k=from+1,to-1 do if phases[k%n].gap then known=false break end end
    if known then
      local gate=to-1
      while gate>from+1 and phases[(gate-1)%n].brake do gate=gate-1 end
      local free,run=0,phases[from].suffix
      for k=from+1,to-1 do
        local p=phases[k%n]
        free=max(free,run+p.prefix,p.seconds)
        run=p.continuous and run+p.seconds or p.suffix
      end
      free=max(free,run+phases[to%n].prefix)
      -- A kink, a brief lift, or a brake in the transition cannot split a group.
      if to-from>=2 and free>=1.45 then cuts[#cuts+1]=gate%n end
    end
  end
  if partial and #cuts<2 then return {} end
  if #cuts==0 then
    -- No independent reset anywhere: compare as one continuous complex.
    cuts[1]=(loaded[1]-1)%n
  end
  table.sort(cuts)
  local groups={}
  for j,first in ipairs(cuts) do
    local after=cuts[j%#cuts+1]
    if after<=first then after=after+n end
    local a={id=first,first=first,last=after-1,anchors={},wrap=after>n,
      visits=0,age=0}
    local point
    for k=first,after-1 do
      local p=phases[k%n]
      if p.gap then a.incomplete=true break end
      if p.bend then
        if not point or point.sign~=p.dir or k>point.last+1 then
          point={first=k,sign=p.dir,peak=k,load=p.load}
          a.anchors[#a.anchors+1]=point
        end
        point.last=k
        if p.load>point.load then point.peak,point.load=k,p.load end
      end
    end
    if not a.incomplete and #a.anchors>0 and after-first>=2 then
      a.start=e[first]
      a.span=e[after%n]+(after>=n and g.len or 0)-a.start
      groups[#groups+1]=a
    end
  end
  return groups
end

-- Whole-lap priority: favour lost time and difficult exits, but rotate
-- through other locations. Never promote an action using the lap time.
function C.review(m)
  for _,g in ipairs(m.groups) do
    local sec,need,motion=0,0,0
    local ok=not g.wrap or m.tail
    for k=g.first,g.last do
      local a
      if g.wrap and k<m.n then a=m.tail and m.tail[k] else a=m.rows[k%m.n] end
      if not a or not a.finish or not a.start or a.badLine or a.n<3 then ok=false break end
      sec=sec+a.finish-a.start
      need=need+a.need/a.n
      motion=motion+(a.turnTV or 0)+(a.gasTV or 0)*.1
    end
    g.age=g.age+1
    g.priority=nil
    if ok then
      g.best=min(g.best or sec,sec)
      g.priority=math.sqrt(need)+min(1.5,(sec-g.best)*2)+min(.6,motion*.15)
    end
  end
end
return C
