-- Run from ai-driver. Only synthetic training is used.
local scenario=arg[1] or 'cockpit'
local frozen=scenario=='frozen'
local missing=scenario=='missing'
local external=scenario=='external'
local disrupted=scenario=='switch' or scenario=='gap'
local log,cut,back={},false,false
learningFixture={rejected=scenario=='gap' and 1 or 0}
function learningFixture.setup(ac,sim)
  if missing then ac.CameraMode=nil sim.cameraMode=nil end
  if external or scenario=='switch' then ac.CameraMode.Drivable,ac.CameraMode.Free=2,6 end
  if external then sim.cameraMode=ac.CameraMode.Free end
  local sink=ac.log
  ac.log=function(s)
    if (s:match('^AD50 ') and not s:match('^AD50 F ')) or s:find('CROSS count=') then log[#log+1]=s end
    sink(s)
  end
end
function learningFixture.tick(car,sim,t)
  if not disrupted then return end
  if not cut and car.lapCount>=2 then cut=t end
  if cut then
    if scenario=='switch' then
      sim.cameraMode=t<cut+3 and ac.CameraMode.Free or ac.CameraMode.Cockpit
    else car.timestamp=car.timestamp+450 end
    if t>=cut+3 then back=true end
  end
end
arg={'compare','wide','low',frozen and 'fixed' or 'self','summary',disrupted and '10' or '6'}
-- This fixture explicitly checks the original three-pass scheduler.
package.path='./AIDriver/?.lua;'..package.path
require('./trials').enablePractice=function() end
dofile('test_loop_050.lua')
local function find(pattern)
  for i,s in ipairs(log) do if s:find(pattern) then return i end end
end
if frozen then
  assert(not find('^AD50 start') and not find('^AD50 score'))
else
  local finish=assert(find('explore reason=finish'))
  local n=tonumber(log[finish]:match('windows=(%d+)'))
  print(scenario,log[finish])
  if external then
    assert(n==0 and not find('AD50 zone') and not find('AD50 score'))
    assert(find('pause begin reason=camera') and find('pause end reason=camera'))
    assert(not find('health warning') and not find('discovery'))
  else
    assert(n>0,'normal cockpit collected zero forecasts')
    assert(not find('health warning'))
    assert(find('health reason=finish frames=[1-9]%d* usable=[1-9]%d* selected=[1-9]'))
    if not disrupted then
      assert(find('AD50 effect .*reason=observed requested=true'))
      -- Do not require a losing experiment to produce a win. Verify
      -- every resolved result against its measured gain and noise band.
      local evaluated=0
      for _,s in ipairs(log) do
        local gain,decision,band=s:match('AD50 score .*gain=([%d.-]+) decision=(%w+) .*band=([%d.]+)')
        if gain then
          gain,band=tonumber(gain),tonumber(band)
          if math.abs(math.abs(gain)-band)>.00011 then
            local expected=gain>band and 'retest' or gain< -band and 'slower' or 'unresolved'
            assert(decision==expected,s)
            evaluated=evaluated+1
          end
        end
      end
      assert(evaluated>0)
      -- Keep an explicit positive control for the retest branch.
      dofile('test_interval.lua')
      assert(not find('pause begin'))
    else
      local why=scenario=='switch' and 'camera' or 'clock%-gap'
      local abort=assert(find('interrupt reason='..why))
      if scenario=='gap' then
        assert(find('CROSS count=3 valid=false') and find('CROSS count=4 valid=true'))
      end
      assert(back and find('AD50 cancel') and find('AD50 score')>abort)
      local resumed=assert(find('pause end reason='..why))
      assert(resumed>abort and find('AD50 effect')>resumed)
      local phase1,phase2,phase3
      for i=resumed+1,#log do
        if log[i]:find('AD50 pass .*phase=1 ') then phase1=i end
        if log[i]:find('AD50 pass .*phase=2 ') then phase2=i end
        if log[i]:find('AD50 pass .*phase=3 ') then phase3=i end
        if log[i]:find('AD50 score ') then
          assert(phase1 and phase2 and phase3 and phase1<phase2 and phase2<phase3)
          break
        end
      end
      assert(find('pause begin reason='..why) and find('pause end reason='..why..' seconds='))
    end
  end
end
learningFixture=nil
print('PASS 054',scenario)
