-- Device-independent arbitration. The adapter alone may acquire the car.
local H={delay=1.25}
function H.new()
  return {mode='key',finishLap=false,quiet=0,pressed=0}
end
function H.clear(h)
  h.waiting,h.quiet,h.pressed,h.intent=false,0,0,false
end
function H.yieldCar(h,automatic,intent)
  H.clear(h)
  h.waiting=h.mode=='seamless' and automatic
  h.intent=intent
end
function H.toggle(h,active,finishing,atPit)
  if not active then return 'start' end
  if h.mode~='training' then return 'manual' end
  if finishing then return 'hold' end
  return h.finishLap and not atPit and 'line' or 'stop'
end
function H.touch(h,p,dt)
  if not p then h.pressed=0 return false end
  local active=p.brake>.055 or p.gas>.08 or p.turn>.15
  h.pressed=active and h.pressed+math.min(dt,.04) or 0
  return p.brake>.18 or h.pressed>=.055
end
function H.resume(h,p,safe,dt,reason)
  if not h.waiting then return false end
  if h.mode~='seamless' or not p or dt<0 or dt>.15 then
    H.clear(h)
    return false,not p and '设备断开' or '计时中断'
  end
  if p.brake>.055 or p.gas>.08 or p.turn>.15 then h.intent=true end
  -- A button release on its own never arms a rolling takeover. Require real
  -- intervention followed by a centered wheel, idle pedals and a clear straight.
  local why
  if not h.intent then why='等待人工操作'
  elseif p.brake>=.025 then why='请松刹车'
  elseif p.gas>=.025 then why='请松油门'
  elseif p.turn>=.035 then why='方向未回正'
  elseif not safe then why=reason or '等待直道' end
  if why then h.quiet=0 return false,why end
  h.quiet=h.quiet+dt
  if h.quiet>=H.delay then H.clear(h) return true end
  return false,('交还 AI %.1f s'):format(H.delay-h.quiet)
end
function H.project(t,s,pos)
  local origin=math.floor(s*t.n)
  local found,dist=nil,math.huge
  for j=origin-3,origin+3 do
    local i=j%t.n
    local a,b=t.p[i],t.p[(i+1)%t.n]
    local x,z=b.x-a.x,b.z-a.z
    local u=math.min(1,math.max(0,((pos.x-a.x)*x+(pos.z-a.z)*z)/(x*x+z*z)))
    local d=(pos.x-a.x-u*x)^2+(pos.z-a.z-u*z)^2
    if d<dist then found,dist=i,d end
  end
  return found,math.sqrt(dist)
end
return H
