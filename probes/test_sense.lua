-- Exercise the CSP callbacks with synthetic clock, fake image and no game.
local s={isOnlineRace=true,carsCount=1,isLive=true,cameraMode=1,focusedCar=0,isWindowForeground=true,
  windowWidth=1280,windowHeight=720}
local t,logs,n,click=0,{},0,false
os.preciseClock=function() return t end
script={}
ui={text=function() end,button=function(label)
  if click and label:find('Sample:') then click=false return true end
  return false
end}
ac={getSim=function() return s end,getCar=function() return {ffbFinal=.4} end,
  onRelease=function() end,onSessionStart=function() end,CameraMode={Cockpit=1},ScreenshotFormat={JPG=1},
  log=function(m) logs[#logs+1]=m end,
  makeSimpleScreenshot=function(fmt,cb) n=n+1 cb(nil,string.char(255,216)..'dummy') end}
dofile('probes/DriverSense/DriverSense.lua')
local function step(now)
  t=now
  s.frame=#logs
  script.update(.016)
end
step(1)
assert(#logs==1)
s.isOnlineRace=false
step(2)
step(4.99)
assert(n==0)
step(5)
assert(n==1)
click=true
script.windowMain()
step(100)
assert(n==2)
click=true
script.windowMain()
step(400)
assert(n==3)
s.isOnlineRace=true
step(401)
assert(n==3 and logs[#logs]:find('inactive'))
assert(logs[#logs]:find('fg=3,') and logs[#logs]:find(',3,2,0,'))
-- Simulate a game which retains only start/stop. Exercise real async callbacks.
s.isOnlineRace=false
local pending
ac.makeSimpleScreenshot=function(fmt,cb) pending=cb end
ui.button=function(label) return label=='Run again' end
t=500
script.windowMain()
step(501)
step(503)
t=503.012
pending(nil,string.char(255,216)..'test')
step(503.06)
s.isWindowForeground=false
t=503.07
pending(nil,string.char(255,216)..'test')
step(504)
t=504.01
pending(nil,string.char(255,216)..'test')
step(1403)
assert(logs[#logs]:find('reason=complete') and logs[#logs]:find('bg=1,'))
assert(logs[#logs]:find('fg=2,0.060000,2,0.000000,1,0,1,',1,true))
print(logs[#logs])
print('Offline guard, baseline, duration switches and stop passed')
