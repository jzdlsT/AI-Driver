-- Run under texlua --safer --nosocket, synthetic input only.
package.path='./AIDriver/?.lua;'..package.path
local A=require('./axle_budget')
local G=require('./gearbox')
local pickup,trail,shift=A.pickup,A.trail,G.advantage
local pg,bt,su,fg,fb,sg=0,0,0,0,0,0
local variant=arg[4]
local stats={0,0,0,0,0,0,0}
local preview=A.preview
A.preview=function(a,...)
  preview(a,...)
  stats[1]=stats[1]+1
  if a.forecast then stats[2]=stats[2]+1 end
end
A.pickup=function(a,g,...)
  local now,u=...
  stats[3]=stats[3]+1
  local adjusted=pickup(a,g,...)
  if a.forecast and a.rebound and a.rebound>0 then stats[4]=stats[4]+1 end
  if g>now and a.forecast and a.futureU>u then stats[5]=stats[5]+1 end
  if adjusted<g then pg,fg=pg+1,fg+g-adjusted end
  if variant=='noGas' or variant=='stock' then return g end
  return adjusted
end
A.trail=function(a,b,...)
  stats[6]=stats[6]+1
  local adjusted=trail(a,b,...)
  if adjusted<b then bt,fb=bt+1,fb+b-adjusted end
  if variant=='noBrake' or variant=='stock' then return b end
  return adjusted
end
G.advantage=function(...)
  local x=shift(...)
  if x then stats[7]=stats[7]+1 end
  if x and x>0 then su,sg=su+1,sg+x end
  if variant~='stock' then return x end
end
local track,car,laps=arg[1],arg[2],arg[3] or '8'
local ctrl,prevG,prevB,n,gas,brake,up,down=nil,0,0,0,0,0,0,0
learningFixture={hz=tonumber(arg[5]),mu=tonumber(arg[6]),setup=function(api,sim)
  local old=api.overrideCarControls
  local log=api.log
  api.log=function(msg)
    if msg:find('^AD50 guard ') or msg:find('recovery=Rejoin') then print('EVENT',msg:sub(1,118)) end
    log(msg)
  end
  api.overrideCarControls=function(...)
    ctrl=old(...)
    return ctrl
  end
end,tick=function(c,s,t)
  if not ctrl or c.lapCount<1 then return end
  gas=gas+math.abs(ctrl.gas-prevG)
  brake=brake+math.abs(ctrl.brake-prevB)
  if ctrl.gearUp then up=up+1 elseif ctrl.gearDown then down=down+1 end
  prevG,prevB,n=ctrl.gas,ctrl.brake,n+1
end}
if track=='local-geometry' then
  learningFixture.circuit=function()
    -- Coordinates generated locally with test_driver.load_track. No speed
    -- samples, player records or racing line files are shipped in the repo.
    dofile('../build/ai/073-geometry.lua')
    slug='local-geometry'
  end
elseif track=='linked' or track=='sweeper' or track=='esses' then
  -- Opposite halves share tangent profiles rotated by pi. Arc length is
  -- uniform and the endpoint closes without a curvature discontinuity.
  learningFixture.circuit=function()
    local n=track=='sweeper' and 520 or 640
    length,points,slug=n*1.8,{},'synthetic-'..track
    local x,z=0,0
    for i=0,n-1 do
      local t=i*2*math.pi/n
      local heading=t+.49*math.sin(2*t)+.17*math.sin(6*t)
      if track=='sweeper' then heading=t+.20*math.sin(6*t)+.04*math.sin(16*t) end
      if track=='esses' then heading=t+.34*math.sin(6*t)+.055*math.sin(10*t) end
      points[i+1]={x,z,6.5,6.5}
      x,z=x+1.8*math.cos(heading),z+1.8*math.sin(heading)
    end
    assert(math.abs(x)+math.abs(z)<.0001)
  end
end
arg={'compare',track,car,'self','summary',tostring(tonumber(laps)+1)}
dofile('test_loop_050.lua')
print('TV',track,car,gas,brake,up,down,n)
print('APPLIED',pg,bt,su,fg,fb,sg)
print('SUPPORT',table.unpack(stats))
