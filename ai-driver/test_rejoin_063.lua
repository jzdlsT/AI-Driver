-- Closed-loop test: clock event on a moving car, after successful load trials.
package.path='./AIDriver/?.lua;'..package.path
local Trials=require('./trials')
local P=require('./practice')
local mode=arg[1] or 'short'
local t0,restore,active,confirmed,cutLap
local enable=Trials.enablePractice
function Trials.enablePractice(t)
  enable(t)
  active=t
end
-- The clock glitch changes neither AC's ruling nor the path travelled.
-- Check the scoring decision separately from the seven legal laps.
local cross=Trials.cross
local checked=false
function Trials.cross(t,model,valid,remaining,timed,...)
  if t0 and not checked then
    assert(not t.ready)
    if mode=='jump' then assert(not valid and not timed) else assert(timed) end
    checked=true
  end
  return cross(t,model,valid,remaining,timed,...)
end
learningFixture={rejected=0,setup=function(ac,sim)
  local sink=ac.log
  ac.log=function(msg)
    if msg:find('practice restored=accepted') then restore=true end
    sink(msg)
  end
end,tick=function(car,sim,t)
  if not t0 and car.lapCount==4 and car.splinePosition>.20 then
    t0=t
    cutLap=car.lapCount
    assert(active.ready)
    for _,c in pairs(active.practice.cells) do
      if c.base>1 then confirmed=true end
    end
    assert(confirmed)
  end
  if t0 then
    car.timestamp=car.timestamp+(mode=='jump' and 450 or 175)
    if car.lapCount==cutLap and t>t0+2 then
      assert(not active.ready and not next(active.practice.rows))
      for _,c in pairs(active.practice.cells) do assert(not c.pending and not c.probe) end
      if mode=='jump' then assert(not active.restore) end
    end
    if car.lapCount==cutLap and active.restore==1 then
      for _,c in pairs(active.practice.cells) do
        if c.base>1 and c.value==c.base then confirmed='restored' end
      end
    end
  end
end}
arg={'compare','wide','high','self','summary','8'}
dofile('test_loop_050.lua')
assert(t0 and checked)
if mode=='jump' then assert(not restore)
else assert(restore and confirmed=='restored') end
print('PASS 063 clock',mode)
