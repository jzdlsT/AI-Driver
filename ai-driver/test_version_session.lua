-- Isolated synthetic circuit. Exercise the full game-side callback path.
local ref=arg[1]=='A'
if ref then
  package.path='./AIDriver/?.lua;'..package.path
  local p=require('./protocol')
  p.select=function() return p.modes[1] end
end
local chase=arg[1]=='chase'
local starts,passes,ends,normal=0,0,0,0
local report
learningFixture={tick=function() end,setup=function(api,sim)
  api.CameraMode={Cockpit=0,Drivable=2,Free=6}
  sim.cameraMode,sim.focusedCar=chase and api.CameraMode.Drivable or api.CameraMode.Cockpit,0
  local get=api.storage
  api.storage=function(layout,k)
    if k:match('^lab05') or k:match('^trial062:') or k:match('^group068:') then normal=normal+1 end
    local db=get(layout,k)
    if k=='benchmark1:last:' then report=db end
    if layout.mode then db.mode,db.goal='key',13 end
    return db
  end
  ui.button=function(label)
    if starts==0 and label:find('Benchmark') then return true end
  end
  local sink=api.log
  api.log=function(msg)
    if chase then assert(not msg:find('pause begin reason=camera',1,true)) end
    if msg:match('^ADBench start') then starts=starts+1 end
    if msg:match('^ADBench lap') then passes=passes+1 end
    if msg:match('^ADBench end') then ends=ends+1 print(msg) end
    sink(msg)
  end
end}
arg={'compare','wide','high','self','summary',ref and '41' or '31'}
dofile('test_loop_050.lua')
if ref then
  assert(starts==1 and passes==40 and ends==1 and normal==0)
  assert(report.state=='完成' and report.rows:find('40 / 40') and report.rows:find('已保存 #'))
  assert(report.rows:find('已试 / 总弯组|0 /'))
  print('PASS integrated reference 40, saved and isolated')
  return
end
assert(starts==1 and passes==30 and ends==1 and normal==0)
assert(report.state=='完成' and report.rows:find('30 / 30') and not report.rows:find('不作对照'))
assert(report.rows:find('已试 / 总弯组|2 / 2') and report.rows:find('可比弯组 / 形状数|2 / 4'))
print('PASS integrated 30 attempts, parked, isolated')
