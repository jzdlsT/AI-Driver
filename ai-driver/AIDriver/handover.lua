-- Device-independent arbitration. The adapter alone may acquire the car.
local H={}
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
function H.resume(h,p,safe,dt)
  if not h.waiting then return false end
  if h.mode~='seamless' or not p or dt<0 or dt>.15 then H.clear(h) return false end
  if p.brake>.055 or p.gas>.08 or p.turn>.15 then h.intent=true end
  -- A button release on its own never arms a rolling takeover. Require real
  -- intervention followed by a centered wheel, idle pedals and a clear straight.
  if h.intent and safe and p.turn<.035 and p.gas<.025 and p.brake<.025 then
    h.quiet=h.quiet+dt
  else h.quiet=0 end
  if h.quiet>=1.25 then H.clear(h) return true end
  return false
end
return H
