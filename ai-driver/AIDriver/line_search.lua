-- Solo engineering runs only. One alternating reference / trial / reference
-- per linked section. Keep the measured trajectory separate from the aim.
local L={}
local Groups=require('./group_search')
local min,max,abs,floor=math.min,math.max,math.abs,math.floor

function L.sample(a,f)
  if not f.offset or not f.left or not f.right then return end
  a.badLine=a.badLine or f.merging or f.status and f.status~='ok'
  a.lo=min(a.lo or math.huge,-f.left)
  a.hi=min(a.hi or math.huge,f.right)
  a.points=(a.points or 0)+1
  a.off=(a.off or 0)+f.offset
  a.command=(a.command or 0)+(f.lineOffset or 0)
  a.first=a.first or f.offset
  a.last=f.offset
  a.angle=a.angle or f.heading
end

local function measure(m,z)
  local r={time=0}
  for j=z.first,z.last do
    local a=m.rows[j]
    if not a or a.badLine or not a.points or a.points<3 or not a.start or not a.finish
        or a.finish<=a.start or not a.vIn or not a.vOut then return end
    r.time=r.time+a.finish-a.start
    if j==z.first then r.v,r.entry,r.angle=a.vIn,a.first,a.angle or 0 end
    if j==z.i then r.mid,r.cmd=a.off/a.points,a.command/a.points end
    r.exit,r.at=a.vOut,a.last
  end
  return r
end

function L.locked(m,i)
  if m.grid then return Groups.locked(m,i) end
  local z=m.route
  return z and i>=z.first-1 and i<=z.last+1
end

function L.cancel(m,i)
  if m.grid then return Groups.cancel(m,i) end
  if m.route and (not i or L.locked(m,i)) then
    m.log(('line discarded=interrupted cell=%d'):format(m.route.i))
    m.route=nil
  end
  if i and m.paths then m.paths[i]=nil end
end

-- C2-continuous compact bump. Distance, offset in metres, second
-- derivative in inverse metres. No aiming outside the local corridor.
function L.shape(m,s,baseline,ahead)
  if m and m.grid then return Groups.shape(m,s,baseline,ahead) end
  if not m or not m.paths then return 0,0 end
  local x=s/m.width
  local z=m.route
  local y,k=0,0
  for i=floor(x)-1,floor(x)+1 do
    local h=m.paths[i] or 0
    if not baseline and z and z.phase==2 and z.i==i then h=h+z.step end
    if h~=0 then
      local u=(x-i-.5)/1.5
      local w=1-u*u
      y=y+h*w^3
      k=k+6*h*w*(5*u*u-1)/(1.5*m.width)^2
    end
  end
  return y,k
end

local function comparable(a,b)
  return abs(a.v-b.v)<1.4 and abs(a.entry-b.entry)<.55 and abs(a.angle-b.angle)<.055
end

function L.cross(m,remaining,partial)
  if m.grid then return Groups.cross(m,remaining,partial) end
  if not partial then m.round=(m.round or 0)+1 end
  local z=m.route
  if z then
    local r=measure(m,z)
    if not r then
      if partial and (not remaining or remaining>=4-z.phase) then
        m.log(('line retry=%d phase=%d'):format(z.i,z.phase))
        return
      end
      m.log('line discarded=incomplete')
      m.route=nil
      return
    end
    if z.phase==1 then z.a,z.phase=r,2 return end
    if z.phase==2 then z.b,z.phase=r,3 return end
    local a,b=z.a,z.b
    local delta=(a.time+r.time)/2-b.time
    local shift=b.mid-(a.mid+r.mid)/2
    local result='unmatched'
    if comparable(a,b) and comparable(r,b) and abs(r.time-a.time)<.02*a.time
        and shift/z.step>.2 and (b.cmd-(a.cmd+r.cmd)/2)/z.step>.2 then
      local cost=max(0,b.v-(a.v+r.v)/2)*a.time/max(5,a.v)
      if delta>cost+max(.025,abs(a.time-r.time)*.5) and b.exit>=(a.exit+r.exit)/2-.4
          and abs(b.at-(a.at+r.at)/2)<.75 then
        m.paths[z.i]=(m.paths[z.i] or 0)+z.step
        result='faster'
      else result='reject' end
    end
    m.steps[z.i]=result=='faster' and z.step or -z.step*.75
    m.log(('line cell=%d result=%s step=%.3f measured=%.3f gain=%.3f'):format(z.i,result,z.step,shift,delta))
    m.route=nil
    return
  end
  if partial or (remaining and remaining<3) or m.round<7 or m.n<12 then return end
  m.steps=m.steps or {}
  local best=0
  local paths=m.paths or {}
  for i=3,m.n-6 do
    local a=m.rows[i]
    if a and a.points and a.n>3 and a.steer/a.n>.035 and not a.badLine then
      local last=i+2
      while last<min(i+5,m.n-3) do
        local b=m.rows[last]
        if not b or b.n==0 or b.steer/b.n<.04 then break end
        last=last+1
      end
      local trial={i=i,first=i-2,last=last,phase=1}
      local score=a.need/a.n/(m.steps[i] and 1.3 or 1)
      local clear=score>best and measure(m,trial)
      if clear then
        local l,h=a.lo,a.hi
        local fresh=0
        for j=trial.first-1,last+1 do
          if m.cells[j].fresh then fresh=fresh+1 end
          if m.cells[j].hold or m.cells[j].watch or (j~=i and paths[j])
            or m.lift and j>=m.lift.i-1 and j<=m.lift.i+3 then clear=false end
          if abs(j-i)<=1 then l,h=min(l,m.rows[j].lo),min(h,m.rows[j].hi) end
        end
        local step=m.steps[i] or (h>l and .55 or -.55)
        local old=paths[i] or 0
        if step+old>h or step+old< -l then step=-step end
        -- Freeze the baseline before the first pass. Prefer settled
        -- neighbours without requiring simultaneous stagnation.
        score=score/(1+2*fresh)
        if clear and score>best and abs(step)>.08 and step+old<=h and step+old>= -l then
          trial.step=step
          m.route,best=trial,score
        end
      end
    end
  end
  z=m.route
  if z then
    m.paths=paths
    for i=z.first-1,z.last+1 do
      local c=m.cells[i]
      c.value,c.pending,c.ref,c.used,c.probe,c.wait=c.base,nil,nil,nil,nil,nil
    end
    m.log(('line reference=%d from=%d through=%d step=%.3f'):format(z.i,z.first,z.last,z.step))
  else m.log('line deferred=no-continuous-free-window')
  end
end
return L
