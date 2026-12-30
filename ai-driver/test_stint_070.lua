-- Exercise adapter, transient controls, trials and both storage namespaces.
-- Inject instrument sequences only in this test. Not a performance run.
package.path='./AIDriver/?.lua;'..package.path
local T=require('./tyre_state')
local A=require('./axle_budget')
local old,observe=T.cross,A.observe
local lap,down,up,active,abort=0,0,0,0,0
local base,low,prior
T.cross=function(t,valid)
  local adjusted=t.adjusted
  T.resetLap(t)
  t.adjusted=adjusted
  if valid then
    lap=lap+1
    local weak=lap>=4 and lap<=9
    for j=0,680 do
      T.sample(t,j*.05,weak and 124 or 144,3,.54,0,weak and .14 or .12)
    end
  end
  return old(t,valid)
end
A.observe=function(a,time,k,gear,rpm,g,b,stop,drag)
  if lap==2 and time%2<.35 then rpm=rpm*1.14 end
  observe(a,time,k,gear,rpm,g,b,stop,drag)
end
learningFixture={tick=function() end,setup=function(api,sim)
  local get,sink=api.storage,api.log
  api.storage=function(layout,k)
    local db=get(layout,k)
    if k:match('^lab051:') and not k:find('wheel:') then base=db end
    if k:match('^low070:') and not k:find('wheel:') then low=db end
    return db
  end
  api.log=function(msg)
    if msg:find('grip%-bank from=base') then down=down+1 prior=base.model end
    if msg:find('grip%-bank from=low') then
      up=up+1
      assert(low and #low.model>0 and prior==base.model and prior~=low.model)
    end
    if msg:find('interrupt reason=grip%-change') then abort=abort+1 end
    if msg:find('correctionFrames=') then active=active+tonumber(msg:match('correctionFrames=(%d+)')) end
    sink(msg)
  end
end}
arg={'compare','wide','high','self','summary','14'}
dofile('test_loop_050.lua')
print('grip transitions',down,up,active,abort)
assert(down==1 and up==1 and active>0 and abort>=5)
print('PASS independent storage, interrupted trials, restored baseline, forced tachometer flare')
