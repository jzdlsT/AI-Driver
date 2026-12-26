-- Driver-side inputs: indicated speed responses, pedal/steer commands, FFB.
-- Vehicle dimensions convert steering demand to an approximate lateral scale
-- only in the engineering planner. Never infer an aero coefficient from this.
local R=require('./response')
local M={}
local min,max,abs,sqrt,floor=math.min,math.max,math.abs,math.sqrt,math.floor
local function clip(x,a,b) return min(b,max(a,x)) end

-- Require replicated steering force roll-off relative to a lower demand
-- within the same sign, pedal phase and 20 km/h speed band. Saturated FFB
-- is rejected upstream. A single transient does not locate the boundary.
local function lateral(w,band,cfg,nominal)
  local estimates={}
  for sign=0,1 do
    local start=band*120+sign*20
    local ref
    for j=1,19 do
      local r=w.cells[start+j]
      if r and r.n>=8 and r.f>.035 then
        if not ref then ref=r
        elseif r.x>ref.x+.03 then
          local gain=r.x/ref.x
          local se=sqrt(r.var/((r.n-1)*r.n)+ref.var*gain^2/((ref.n-1)*ref.n))
          if ref.f*gain-r.f>2*se+.035 then
            local v=(band*20+10)/3.6
            local steer=(ref.x+r.x)*.5
            local y=v*v*math.tan(steer*(cfg.lock or .5))/
              ((cfg.wheelbase or 2.65)*(1+(cfg.understeer or .00032)*v*v))
            if y>nominal*.4 and y<nominal*2.6 then estimates[#estimates+1]=y end
            break
          end
        end
      end
    end
  end
  if #estimates==2 and abs(estimates[1]-estimates[2])<nominal*.35 then
    return nominal+.35*((estimates[1]+estimates[2])*.5-nominal),true
  end
  return nominal,false
end

-- Only count pooled straight-braking observations once. Evidence from
-- nearby speeds can reduce uncertainty, never replace local brake gain.
local function support(model,kmh,prior)
  local w=0
  for j=0,15 do
    local r=model.cells[20000+j*2]
    if r then
      local lower=r.mean-sqrt(r.m2/max(1,r.w))
      local credible=clip((lower/prior-.85)/.2,0,1)
      w=w+credible*r.w/(1+((kmh/3.6-j*12)/15)^2)
    end
  end
  return w/(w+3)
end

function M.reserve(a,v,trust)
  local f=clip(v*.18-.5,0,22.99999)
  local i=floor(f)
  local w=a and ((a[i].support or 0)*(1-f+i)+(a[i+1].support or 0)*(f-i)) or 0
  return .63+.19*trust+.12*w*(1-trust)
end

function M.build(b,cfg,gears)
  local a={supported=0,n=b.model.n}
  local cold=1/sqrt(1+b.model.n/50)
  for band=0,23 do
    local kmh=band*20+10
    local drive,stop,confidence=0,cfg.braking,0
    for g=1,gears or 6 do
      local x,y,_,w,u,s,sx,sy=R.predict(b.model,kmh,g,0,cfg.thrust,cfg.braking)
      if w>.25 then drive=max(drive,x-w*sx) end
      if u>confidence then stop,confidence=y-u*sy,u end
    end
    local lat,found=lateral(b.ffb,band,cfg,cfg.lateral*1.17)
    if found then a.supported=a.supported+1 end
    local w=support(b.model,kmh,cfg.braking)
    a[band]={support=w,drive=drive>0 and drive or min(cfg.thrust,240/max(1,kmh/3.6)),
      brake=max(1,stop*(.63+.19*confidence+.12*w*(1-confidence))),lat=lat*(1-.075*cold)}
  end
  return a
end

function M.get(a,v)
  local f=clip(v*.18-.5,0,22.99999)
  local i=floor(f)
  local p,q=a[i],a[i+1]
  f=f-i
  return p.lat+(q.lat-p.lat)*f,p.drive+(q.drive-p.drive)*f,p.brake+(q.brake-p.brake)*f
end

-- Closed-loop relative scoring. Iterate braking and acceleration to carry
-- constraints across the seam. Only a scalar estimate leaves the planner.
function M.score(p,n,cfg)
  local env=cfg.envelope
  local v={}
  for i=0,n-1 do
    local k=max(.0001,abs(p[i].k))
    local speed=sqrt(cfg.lateral*1.17/k)
    for _=1,2 do speed=sqrt(M.get(env,speed)/k) end
    v[i]=min(cfg.top or 100,speed)
  end
  for _=1,2 do
    for i=n-1,0,-1 do
      local u=v[(i+1)%n]
      if v[i]>u then
        local y,_,b=M.get(env,u)
        local use=p[i].k*u*u/y
        v[i]=min(v[i],sqrt(u*u+2*p[i].ds*b*sqrt(max(0,1-use*use))))
      end
    end
    for i=0,n-1 do
      local j,u=(i+1)%n,v[i]
      local y,x=M.get(env,u)
      local use=p[i].k*u*u/y
      local drive=min(x,y*sqrt(max(0,1-use*use)))
      v[j]=min(v[j],sqrt(max(1,u*u+2*p[i].ds*(drive-.18-.00038*u*u))))
    end
  end
  local time=0
  for i=0,n-1 do time=time+2*p[i].ds/(v[i]+v[(i+1)%n]) end
  return time
end
return M
