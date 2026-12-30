-- Write-only AC diagnostics. No caller reads telemetry back into the driver.
local T={}
local keys={'seq','time_s','physics_ms','dt_s','lap','attempts','spline','speed_kmh','gear','rpm','gas','brake','steer_deg',
  'gas_cmd','brake_cmd','steer_cmd','clutch_cmd','gear_cmd','gas_raw','brake_raw','limit','filter','slip','beta','lat_g','long_g','yaw_rad_s',
  'x','y','z','look_x','look_z','local_x','local_z','fuel','compound','tc_mode','abs_mode','tc_active','abs_active','outside','lap_valid',
  'road_c','grip','wet','wear_rate','ffb','line_err_m','path_err_m','line_offset_m','request_m','utilization','front_margin','rear_margin',
  'transfer','rescue','pit','finish','clock_gap','background','samples','mae','stage','hand','lap_ms','sector_ac','sector_ui','delta_ms','sector_ms','clutch',
  'up_cmd','down_cmd','fault','session_pit','in_lane','progress_m','target_mps','steer_driver','gas_driver','brake_driver',
  'model_gas','model_brake','grip_state','grip_advice','shift_target','gear_change','diverging','replanned','condition',
  'discontinuity','dirty','mixed','course_id','active_shape','damage_0','damage_1','damage_2','damage_3',
  'forecast_conf','forecast_kmh','future_u','future_front','future_rear','pickup_trim','trail_trim','shift_gain_mps','shift_delay_s','physics_dt_ms','shift_early'}
local wheel={'angularSpeed','tyreLoadedRadius','slipRatio','slipAngle','ndSlip','load','surfaceGrip','suspensionTravel',
  'tyreCoreTemperature','tyrePressure','surfaceSectionIndex','tyreWear','tyreVirtualKM','tyreGrain','tyreBlister','tyreFlatSpot',
  'tyreInsideTemperature','tyreMiddleTemperature','tyreOutsideTemperature','brakeTemperature','tyreDirty','tyreStaticPressure'}
local header=table.concat(keys,',')
for _,ax in ipairs({'FL','FR','RL','RR'}) do
  for _,k in ipairs(wheel) do header=header..','..ax..'_'..k end
end
T.header=header
local function field(x)
  if type(x)=='number' then return math.abs(x)<math.huge and ('%.9g'):format(x) or '' end
  if type(x)=='boolean' then return x and '1' or '0' end
  return type(x)=='string' and x:gsub('[,\r\n]',' '):gsub('^[=+@-]','_') or ''
end
local function save(t,file,data)
  if not t.fs.save(t.path..'/'..file,data,true) then error('write failed: '..file) end
end
local function chunk(t)
  if #t.frames+#t.events==0 then return end
  local key=('%06d'):format(t.part+1)
  if #t.frames>0 then save(t,key..'.csv',header..'\n'..table.concat(t.frames,'\n')..'\n') end
  if #t.events>0 then save(t,key..'.log',table.concat(t.events,'\n')..'\n') end
  t.frames,t.events,t.part,t.age={},{},t.part+1,0
end
local function note(t,msg)
  t.events[#t.events+1]=('%.4f\t%s'):format(t.time,tostring(msg):gsub('[\r\n]',' '))
  if #t.events>=1024 then chunk(t) end
end
local function start(t,fs,root,name,meta,track)
  assert(root and root~='' and fs and fs.createDir and fs.save and fs.dirExists,'no file access')
  t.fs=fs
  local dir=root..'/AI-Driver/telemetry'
  if not fs.dirExists(dir) then assert(fs.createDir(dir),'telemetry folder') end
  for i=1,9999 do
    local path=dir..'/'..name..('-%04d'):format(i)
    if not fs.dirExists(path) then
      assert(fs.createDir(path),'cannot create session')
      t.path=path break
    end
  end
  assert(t.path,'cannot allocate unique folder')
  save(t,'session.txt','schema=073\ntraining=false\nhz_target=20\n'..meta..'\n')
  if track then
    local a={'index,x,z,offset_m,curvature,ds_m'}
    for i=0,track.n-1 do
      local p=track.p[i]
      a[#a+1]=('%d,%.5f,%.5f,%.5f,%.7f,%.5f'):format(i,p.x,p.z,p.offset or 0,p.k or 0,p.ds)
    end
    save(t,'route.csv',table.concat(a,'\n')..'\n')
  end
end
local function sample(t,dt,d,c,s,input,sec)
  if s.isPaused or s.isInMainMenu then chunk(t) return end
  if dt<=0 or not s.isLive then return end
  t.time,t.age=t.time+dt,t.age+dt
  if t.next>t.time+1e-7 and (not t.lastLap or t.lastLap==c.lapCount) then return end
  t.next=(math.floor(t.time*20+1e-6)+1)/20
  if t.lastLap and c.lapCount~=t.lastLap then
    note(t,('cross lap=%s ms=%s valid=%s'):format(tostring(c.lapCount),tostring(c.previousLapTimeMs),tostring(c.isLastLapValid)))
    chunk(t)
  end
  local elapsed=t.time-(t.last or 0)
  local physicsDt=c.timestamp and t.physicsTime and c.timestamp-t.physicsTime
  t.physicsTime=c.timestamp
  local gap=elapsed>.2 or (physicsDt and (physicsDt>200 or physicsDt<0)) or false
  if gap then note(t,('clock dt=%.4f physics_ms=%s'):format(elapsed,tostring(physicsDt))) end
  t.last,t.lastLap,t.n=t.time,c.lapCount,t.n+1
  local acc,rot,pos,look,vel=c.acceleration or {},c.localAngularVelocity or {},c.position or {},c.look or {},c.localVelocity or {}
  local a=d.axles or {}
  local m=d.t and d.t.dash and d.t.dash.model or {}
  sec=sec or {}
  local damage=c.damage or {}
  local route=d.trials and d.trials.practice and d.trials.practice.route
  if type(route)~='table' then route={} end
  local v={t.n,t.time,c.timestamp,elapsed,c.lapCount,d.attempts,c.splinePosition,c.speedKmh,c.gear,c.rpm,c.gas,c.brake,c.steer,
    input.gas,input.brake,input.steer,input.clutch,input.requestedGearIndex,d.rawGas,d.rawBrake,d.limit,d.filter,d.slip,d.beta,acc.x,acc.z,rot.y,
    pos.x,pos.y,pos.z,look.x,look.z,vel.x,vel.z,c.fuel,c.compoundIndex,c.tractionControlMode,c.absMode,c.tractionControlInAction,c.absInAction,
    c.wheelsOutside,c.isLapValid,s.roadTemperature,s.roadGrip,s.rainWetness,s.tyreConsumptionRate,c.ffbFinal,d.error,d.pathError,d.lineOffset,
    d.lineRequest,d.utilization,a.front,a.rear,a.transfer,d.recovery~=nil,d.pit~=nil,d.finishing==true,gap,not s.isWindowForeground,
    m.n,m.mae,d.trials and d.trials.stage,t.manual and 'human' or 'AI',c.lapTimeMs,c.currentSector,sec.current,
    sec.delta,sec.running and sec.running.ms,c.clutch,input.gearUp,input.gearDown,d.shiftFault,c.isInPit,c.isInPitlane,d.progress,d.target,
    d.steer,d.gas,d.brake,a.requestGas,a.requestBrake,d.tyres and d.tyres.mode,d.tyres and d.tyres.suggest,d.shift and d.shift.target,
    d.shift~=nil,d.diverging,d.replanned,d.condition,d.discontinuity,d.dirty,d.mixed,route.group and route.group.id,route.path and route.path.variant,damage[0],damage[1],damage[2],damage[3],
    a.forecast,a.forecast and a.predictedSpeed*3.6,a.forecast and a.futureU,a.forecast and a.nextFront,
    a.forecast and a.nextRear,a.forecast and a.feedGas,a.forecast and a.feedBrake,d.shiftAdvantage,d.shiftCost,physicsDt,d.paidShift}
  for i=1,#keys do v[i]=field(v[i]) end
  for i=0,3 do
    local w=c.wheels and c.wheels[i] or {}
    for _,k in ipairs(wheel) do v[#v+1]=field(w[k]) end
  end
  t.frames[#t.frames+1]=table.concat(v,',')
  if t.age>=10 or #t.frames>=200 then chunk(t) end
end
local function close(t,reason,report)
  note(t,'end '..reason)
  chunk(t)
  if report then save(t,'report.txt',report..'\n') end
  save(t,'end.txt',('seconds=%.3f\nsamples=%d\nparts=%d\nreason=%s\n'):format(t.time,t.n,t.part,reason))
  t.closed=true
end
local function call(t,fn,...)
  if not t or t.failed or t.closed then return end
  local ok,why=pcall(fn,t,...)
  if not ok then
    t.failed=true
    if ac and ac.log then pcall(ac.log,'AD telemetry unavailable '..tostring(why)) end
  end
end
function T.open(fs,root,name,meta,track)
  local t={frames={},events={},n=0,part=0,time=0,next=.05,age=0,manual=not track}
  call(t,start,fs,root,name,meta,track)
  return t
end
function T.begin(car,layout,meta,track)
  local ok,t=pcall(function()
    local name=(car..'-'..layout):gsub('[^a-zA-Z0-9_-]','_'):sub(1,64)
    if os and os.date then
      local good,stamp=pcall(os.date,'%Y%m%d-%H%M%S')
      if good and stamp then name=stamp..'-'..name end
    end
    return T.open(io,ac.getFolder(ac.FolderID.AppDataLocal),name,
      'car='..car..'\ntrack='..layout..'\n'..meta,track)
  end)
  return ok and t or {failed=true,manual=not track}
end
local function lap(t,n,ms,valid,eligible,gap,report)
  local row=('%d,%d,%d,%d,%d'):format(n,ms,valid and 1 or 0,eligible and 1 or 0,gap and 1 or 0)
  t.results=t.results or {'attempt,time_ms,valid,eligible,clock_gap'}
  t.results[#t.results+1]=row
  note(t,'result '..row)
  chunk(t)
  save(t,'laps.csv',table.concat(t.results,'\n')..'\n')
  save(t,'report.txt',report..'\n')
end
function T.lap(t,...) call(t,lap,...) end
function T.note(t,msg) call(t,note,msg) end
function T.step(t,dt,d,c,s,input,sec) call(t,sample,dt,d or {},c,s,input or {},sec) end
function T.close(t,why,report) call(t,close,tostring(why),report) end
function T.label(t)
  if not t then return '待录制' end
  if t.failed then return '归档失败' end
  if t.closed then return '已归档' end
  return (t.manual and '手动录制 ' or '录制中 ')..t.n
end
return T
