-- Same synthetic plant and checks, one fresh process per arm.
local mode,track,car,laps=arg[1],arg[2],arg[3],tonumber(arg[4]) or 8
package.path='./AIDriver/?.lua;'..package.path
assert(mode=='standard' or mode=='control' or mode=='fixed' or mode=='placebo'
  or mode=='switch' or mode=='gap' or mode=='external')
if mode=='control' then require('./trials').enablePractice=function() end end
if mode=='placebo' then require('./practice').factor=function() return 1 end end
local count,cut,paused,resumed,after=0
learningFixture={rejected=mode=='gap' and 1 or 0,tick=function(car,sim,t)
  if mode=='external' then sim.cameraMode=2 end
  if mode~='switch' and mode~='gap' then return end
  if not cut and car.lapCount>=2 then cut=t end
  if cut then
    if mode=='switch' then sim.cameraMode=t<cut+3 and 2 or 1
    else car.timestamp=car.timestamp+450 end
  end
end,setup=function(ac,sim)
  if mode=='external' then sim.cameraMode=2 end
  local sink=ac.log
  ac.log=function(s)
    if s:find('^AD50 pause begin') then paused=true end
    if s:find('^AD50 pause end') then resumed=true end
    if s:find('^AD50 group ') or s:find('^AD50 course ') then print(s) end
    if s:find('^AD50 practice ') then
      assert(not paused or resumed)
      if resumed and s:find('asked=[1-9]') then after=true end
      if mode=='placebo' and s:find('asked=') then assert(s:find('observed=0 faster=0 ')) end
      print(s)
      count=count+1
    end
    sink(s)
  end
end}
arg={'compare',track,car,mode=='fixed' and 'fixed' or 'self','summary',tostring(laps+1)}
dofile('test_loop_050.lua')
assert((count==0)==(mode=='fixed' or mode=='control' or mode=='external'))
if mode=='switch' or mode=='gap' then assert(paused and resumed and after) end
