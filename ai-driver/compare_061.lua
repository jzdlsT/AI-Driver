-- One fresh process per scenario. "control" disables the new observer.
local mode,track,car,laps=arg[1],arg[2],arg[3],tonumber(arg[4]) or 8
assert(mode=='standard' or mode=='control' or mode=='fixed' or mode=='budget' or mode=='placebo')
assert(laps>=4 and laps<=30 and laps%1==0)
package.path='./AIDriver/?.lua;'..package.path
if mode=='control' then
  require('./axle_response').observe=function() return {ready=false} end
end
if mode=='placebo' then
  -- Run scheduling and scoring but send no probe to the controller.
  require('./trials').prepare=function(t,d,c) d.probe=nil end
end
local Z=require('./trial_zones')
local pick=Z.pick
Z.pick=function(rows,L,r,h,partial,allowed)
  local candidates=pick(rows,L,r,h,partial,function(z) return z.kind=='carry' and allowed(z) end)
  local selected=pick(rows,L,r,h,partial,allowed)
  local function describe(zones)
    local names={}
    for _,z in ipairs(zones) do names[#names+1]=z.key..'/'..math.floor(z.rank) end
    return table.concat(names,',')
  end
  print('OPTIONS',r,describe(candidates),describe(selected))
  return selected
end
local seen,expected,checks=0,0,0
if mode=='budget' then
  local T=require('./trials')
  local new=T.new
  T.new=function(length,id,logger,store)
    for i=1,15000 do logger('F synthetic') end
    logger('health stress')
    assert(seen==2200 and expected==2200)
    return new(length,id,logger,store)
  end
end
learningFixture={tick=function() end, setup=function(ac)
  local sink=ac.log
  ac.log=function(s)
    if mode=='placebo' then
      assert(not s:find('^AD50 repeat ') and not s:find('^AD50 replica '))
      if s:find('^AD50 score ') then
        checks=checks+1
        assert(s:find('decision=unknown'))
      end
    end
    if s:find('^AD50 F ') then seen=seen+1 end
    if s:find('^AD50 mirror') then
      expected=tonumber(s:match('logged=(%d+)'))
      assert(seen==expected and seen<=2200)
    end
    if s:find('^AD50 release ') or s:find('^AD50 axle reason=finish') or s:find('^AD50 replica ') or s:find('^AD50 repeat ') then print(s) end
    sink(s)
  end
end}
arg={'compare',track,car,mode=='fixed' and 'fixed' or 'self','audit',tostring(laps+1)}
-- This fixture explicitly checks the original three-pass scheduler.
package.path='./AIDriver/?.lua;'..package.path
require('./trials').enablePractice=function() end
dofile('test_loop_050.lua')
if mode=='budget' then assert(seen==2200 and expected==seen) end
if mode=='placebo' then assert(checks>0) end
print('MIRROR',seen,expected)
