-- Offline diagnostics. No driving commands, file writes, network or stored frames.
local sim,car=ac.getSim(),ac.getCar(0)
local clock=os.preciseClock
local active,started,nextShot,pending,serial=false,0,0,nil,0
local endTime,startedOnce=0,false
local duration=90
local function log(s) ac.log('DriverSense '..s) end
-- High rate log entries can disappear. Keep bounded histograms in memory
-- and put all three groups in the same final record as the stop reason.
local groups,previous,lastTick,lastImage,nextReport
local function bucket()
  return {n=0,max=0}
end
local function add(h,seconds)
  local ms=math.max(0,seconds*1000)
  local bin=math.min(math.ceil(ms-1e-7),1001)
  h[bin]=(h[bin] or 0)+1
  h.n=h.n+1
  h.max=math.max(h.max,ms)
end
local function group()
  return {ticks=0,span=0,ffb=0,shots=0,duplicates=0,cross=0,
    tick=bucket(),gap=bucket(),lag=bucket()}
end
local function describe(h)
  if h.n==0 then return '0,-,-' end
  local rank=math.ceil(h.n*.95)
  for i=0,1001 do
    rank=rank-(h[i] or 0)
    if rank<=0 then return ('%d,%d,%.3f'):format(h.n,i,h.max) end
  end
end
local function pack(g)
  local span=g.ffb>0 and ('%.6f'):format(g.hi-g.lo) or '-'
  return ('%d,%.6f,%d,%s,%d,%d,%d,%s,%s,%s'):format(
    g.ticks,g.span,g.ffb,span,g.shots,g.duplicates,g.cross,
    describe(g.tick),describe(g.gap),describe(g.lag))
end
local function summary()
  return ' base='..pack(groups.base)..' fg='..pack(groups.fg)..' bg='..pack(groups.bg)
end
local function eligible()
  return not sim.isOnlineRace and sim.carsCount==1 and sim.isLive and
    not sim.isReplayActive and not sim.isPaused and not sim.isInMainMenu and
    sim.cameraMode==ac.CameraMode.Cockpit and sim.focusedCar==0
end
local function stop(reason)
  if active then log(('stop t=%.6f reason=%s'):format(clock(),reason)..summary()) end
  active,pending=false,nil
end
local function start()
  if active or not eligible() then return end
  started=clock()
  startedOnce,active,nextShot,endTime=true,true,started+3,started+3+duration
  groups={base=group(),fg=group(),bg=group()}
  previous,lastTick,lastImage,nextReport=nil,nil,nil,started+5
  log(('start t=%.6f w=%d h=%d duration=%d'):format(started,sim.windowWidth,sim.windowHeight,duration))
end
ac.onRelease(function() stop('release') end)
ac.onSessionStart(function() stop('session') end)
function script.update(dt)
  if not startedOnce and eligible() then start() end
  if not active then return end
  local now=clock()
  if not eligible() then stop('inactive') return end
  if now>=endTime then stop('complete') return end
  local front=sim.isWindowForeground
  local g=now<started+3 and groups.base or (front and groups.fg or groups.bg)
  if previous==g then
    add(g.tick,now-lastTick)
    g.span=g.span+now-lastTick
  else
    lastImage,g.signature=nil,nil
  end
  previous,lastTick=g,now
  g.ticks=g.ticks+1
  local f=car.ffbFinal
  if type(f)=='number' and f==f and math.abs(f)<1e6 then
    g.ffb=g.ffb+1
    g.lo,g.hi=math.min(g.lo or f,f),math.max(g.hi or f,f)
  end
  if now>=nextReport then
    log(('progress t=%.6f'):format(now)..summary())
    nextReport=now+5
  end
  if pending and now-pending>1 then stop('timeout') return end
  if pending or now<nextShot then return end
  nextShot=now+.05
  serial=serial+1
  local id=serial
  pending=now
  local ok=pcall(ac.makeSimpleScreenshot,ac.ScreenshotFormat.JPG,function(err,data)
    if not active or pending~=now or id~=serial then return end
    pending=nil
    local done=clock()
    if not eligible() then stop('inactive') return end
    if err or type(data)~='string' or #data<4 or data:byte(1)~=255 or data:byte(2)~=216 then
      stop('bad_image') return
    end
    -- Coarse duplicate indicator only. Never emit image bytes.
    local sig=#data
    for j=1,64 do sig=(sig*131+data:byte(math.ceil(j*#data/64)))%2147483647 end
    if front~=sim.isWindowForeground or previous~=g then
      g.cross=g.cross+1
    else
      g.shots=g.shots+1
      add(g.lag,done-now)
      if lastImage then add(g.gap,done-lastImage) end
      if sig==g.signature then g.duplicates=g.duplicates+1 end
      lastImage,g.signature=done,sig
    end
    if done-now>1 then stop('timeout') end
  end)
  if not ok then stop('api_error') end
end
function script.windowMain()
  ui.text(active and ('Measuring cockpit: %.0f s left'):format(math.max(0,endTime-clock())) or 'Idle - solo cockpit only')
  if groups then
    ui.text(('JPG front %d / back %d, FFB %d'):format(groups.fg.shots,groups.bg.shots,
      groups.fg.ffb+groups.bg.ffb))
  else ui.text('Timing and FFB only. No controls.') end
  if ui.button(('Sample: %d s (+3 s baseline)'):format(duration)) then
    duration=duration==90 and 300 or (duration==300 and 900 or 90)
    if active then
      endTime=started+3+duration
      log(('duration t=%.6f duration=%d'):format(clock(),duration))
    end
  end
  if ui.button(active and 'Stop' or 'Run again') then
    if active then stop('manual') else start() end
  end
end
log('ready v=0.1.1')
