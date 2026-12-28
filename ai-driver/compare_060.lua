-- Run in a fresh Lua 5.3 process per case. No game, personal records or network.
-- compare_060.lua standard wide high 8
local mode,track,car,laps=arg[1],arg[2],arg[3],tonumber(arg[4]) or 8
assert(({standard=true,early=true,long=true,shadow=true,fixed=true})[mode])
assert(({wide=true,tight=true,holdout=true,blind=true})[track])
assert(({high=true,low=true,mid=true,blind=true})[car])
assert(laps>=4 and laps<=30 and laps%1==0)

package.path='./AIDriver/?.lua;'..package.path
local T=require('./trials')
local new=T.new
T.new=function(...)
  local t=new(...)
  t.early=mode=='early'
  return t
end
if mode=='long' then
  -- Evaluate only the far timing gate. Do not change action duration.
  local E=require('./interval')
  local compare=E.compare
  local calls=0
  E.compare=function(a,c,b,tol)
    calls=calls+1
    if calls%3~=0 then return {decision='unknown',reason='extend-window'} end
    return compare(a,c,b,tol)
  end
end
if mode=='shadow' then
  local Exit=require('./exit_response')
  local apply=Exit.apply
  Exit.apply=function(d,c,g,base,reserve)
    return apply(d,c,g,base,reserve,nil)
  end
end
local trial,observed=0,0
learningFixture={tick=function() end, setup=function(ac)
  local sink=ac.log
  ac.log=function(s)
    if s:find('^AD50 response') or s:find('^AD50 discovery outlap=') then print(s) end
    if s:find('^AD50 effect site=exit') then
      trial=trial+1
      if s:find('reason=observed') then observed=observed+1 end
    end
    sink(s)
  end
end}

arg={'compare',track,car,mode=='fixed' and 'fixed' or 'self','audit',tostring(laps+1)}
-- This fixture explicitly checks the original three-pass scheduler.
package.path='./AIDriver/?.lua;'..package.path
require('./trials').enablePractice=function() end
dofile('test_loop_050.lua')
if mode=='shadow' then assert(observed==0) end
print('EXIT',trial,observed)
