-- Optional, read-only engineering window. Never receives driver inputs or storage handles.
local Pit=require('./pit_exit')
local Controls=require('./controls')
local E={}
local function finite(n) return type(n)=='number' and math.abs(n)<1e7 end
local function field(o,k)
  local ok,value=pcall(function() return o[k] end)
  if ok then return value end
end
function E.fuel(fuel,perLap,rate,left)
  local info={}
  if finite(fuel) and fuel>=0 then info.litres=fuel end
  if rate==0 then info.off=true return info end
  if not info.litres or not finite(perLap) or perLap<=0 then return info end
  info.per,info.laps=perLap,fuel/perLap
  if left and left>0 then info.margin=fuel-left*perLap end
  return info
end

function E.times(a)
  local out={rows={}}
  if not a or a.n<2 then return out end
  out.custom,out.best=a.gates~=nil,a.best
  local sum,full=0,true
  for i=1,a.n do
    local ms=a.pb[i]
    local last=a.last[i] and a.last[i].ms
    if ms then sum=sum+ms else full=false end
    out.rows[i]={pb=ms,last=last,loss=last and ms and last-ms or nil}
  end
  if full then out.ideal=sum end
  return out
end

local function conditions()
  local docs=ac.getFolder(ac.FolderID.ACDocuments)
  local a=ac.INIConfig.load(docs..'/cfg/assists.ini')
  local b=ac.INIConfig.load(docs..'/templates/custom.ini')
  local names={'TYRE_WEAR','TRACTION_CONTROL','ABS','AUTO_SHIFTER','STABILITY_CONTROL','IDEAL_LINE'}
  local labels={'胎损','TC','ABS','换挡','稳定','理想线'}
  local differences={}
  for i,k in ipairs(names) do
    local x,y=a:get('ASSISTS',k,-1),b:get('ASSISTS',k,-1)
    if x<0 or y<0 then return '未读全' end
    if x~=y then differences[#differences+1]={key=labels[i],value=x..' / '..y} end
  end
  return #differences>0 and (#differences..' 项') or '一致',differences
end
local function route()
  local path=ac.getFolder(ac.FolderID.CurrentTrackLayout)..'/ai/pit_lane.ai'
  if io.fileSize and (io.fileSize(path) or 0)>16*1024*1024 then return end
  return Pit.decode(io.load(path))
end
function E.refresh(d)
  local ok,r=pcall(route)
  d.route=ok and r or nil
  local success,label,diffs=pcall(conditions)
  d.diffs=diffs
  d.template=success and label or '不可读'
end
local function align(route,car)
  local p,l=car.position,car.look
  return Pit.begin(route,{x=p.x,y=p.y,z=p.z,fx=l.x,fz=l.z})~=nil
end
local function axes()
  local cfg=ac.INIConfig.controlsConfig()
  if cfg:get('HEADER','INPUT_METHOD','')~='WHEEL' then return '非方向盘模式' end
  local used={}
  for _,key in ipairs({'STEER','THROTTLE','BRAKES'}) do
    local id,k=cfg:get(key,'JOY',-1),cfg:get(key,'AXLE',-1)
    if id<0 or k<0 or k>7 then return '轴未绑定' end
    local slot=id..':'..k
    if used[slot] then return '轴绑定重复' end
    used[slot]=true
  end
  local a=Controls.inspect()
  return a.turn~=nil and a.gas~=nil and a.brake~=nil and '三轴有信号' or '部分无信号'
end
function E.live(d,sim,car,sectors,remaining)
  local v={fuel=E.fuel(car.fuel,field(car,'fuelPerLap'),field(sim,'fuelConsumptionRate'),remaining),
    times=E.times(sectors),corners={},scan=d.scan,diffs=d.diffs,template=d.template,parked=d.parked}
  local ok,patch=pcall(ac.getPatchVersion)
  v.patch=ok and patch or '—'
  v.interfaces=not not (ac.overrideCarControls and ac.getTrackAISplineSides and ac.tryToStart)
  v.track=ac.hasTrackSpline()
  v.pit=d.route and '可解析' or d.template and '未能验证' or '待停车检查'
  if d.route and (car.isInPit or car.isInPitlane) and d.parked then
    local got,value=pcall(align,d.route,car)
    v.pit=got and (value and '车位匹配' or '未对准出口') or '位置未知'
  end
  v.axes=d.axes
  for i=0,3 do
    local wheel=car.wheels and car.wheels[i]
    local t,p=field(wheel,'tyreCoreTemperature'),field(wheel,'tyrePressure')
    v.corners[i+1]={temp=finite(t) and t or nil,psi=finite(p) and p>0 and p or nil}
  end
  return v
end

-- SHA-256 values for the packaged payload excluding this checksum holder.
local files={
  ['manifest.ini']='f83fd6b2d1710fb9370fa5475f4aad2210160c3fc2e01435e70b3e6d6b7ea198',
  ['AIDriver.lua']='0c5a7242202b59e1b069a60f1568c77544df3564f4a68b9ea8ce926f160281d0',
  ['driver.lua']='e475e4b8e5529a548d32533f667b77eb174dcb10fadef4744cf0ac6d9d11ca59',
  ['experience.lua']='1b570dd294aef60c764f8d2fdd39d8e010db159934552d702fe1710b62b586f1',
  ['racing_line.lua']='7aec22dd7be7ac09c7f0d0d1f3cd1fdbc5dd2fbd9ada222cb1f9c0572dcf5112',
  ['speed_plan.lua']='6c7318abbfcf48286a0c1e8dbf1a98303563d26f33ee8c8cea0df9ccba12c6eb',
  ['pit_exit.lua']='e53c74245b6d26c93b0e4eb74824f3149a9a6dfd66e8ea328e8316850c440cd0',
  ['gearbox.lua']='c7d9039dc5fcb520fc0dc85ff74de1df13c5f8e6fb9a7b1edc2ea6838257cf40',
  ['grip.lua']='7fca21589725cb6bdfa157156428f355e88df656078c304a2a8f11219a917687',
  ['observer.lua']='fbad513e9afcb2dee0be19149f73bd0e24c11705a93d7a378cd1b1aad250903b',
  ['handover.lua']='6b0052ec1d7e513a2dbafb3e2d413c13eb93b2ee0e63bdc7a182e7d01c5b2ca3',
  ['controls.lua']='1af9f28ba255cd33ddf3718a7461603376eac703bc79a9f969a90cb6f6821678',
  ['dynamics.lua']='9c4f663500286b917888a5bf540e5115cd5ccc9b35abadb454238f6b57b22362',
  ['transfer.lua']='8b8fa611211abcb5b9cdd05db3cc05746020a4146d16c64cd61fd2b5445cfbca',
  ['pace_search.lua']='df69e9ea817184c5ad49082ae8db7169f98f1920863110a1f4872fd2b51de1a1',
  ['corridor.lua']='75f0d91160e7c188d02caf5380204c12d2439237c70a4dfd2a9aa59623942a98',
  ['response.lua']='d963ad93025876934789e53345c8e046178fa3c4db04ebb68970ae71c6e6b3dc',
  ['dashboard.lua']='b5a2974b65e8c40068339b8c0650d45ea45f944eb9d055dbdc354a2c39d2b196',
  ['panel.lua']='3f5469b3ef3c205ac8411bd18d79dbae4ba101b8799e5f39b80fa52fe683622c',
  ['steering_response.lua']='f7b19f3209d780dbe89433e4d91ee5fbd6775b96992cfa14cb7f3a39f7ef0614',
  ['action_trace.lua']='492ac5446cfd6d82e6c9da5e1cc2b110b4c07ee9ee17ff1ed60564045ef43b0a',
  ['interval.lua']='633090f09bf0062bb4b42b92e56236cdd8de7f06089d24e37cab206d94fd91e8',
  ['trial_zones.lua']='8f12aadddc8210d1b547793e27cc5ec31d541ba873cc12dda7b71d3c603221d6',
  ['trial_actions.lua']='8e576e5a4d7629a81f599b1cfb400eb14a553e214905844cf9c3946dba88fab6',
  ['corner_response.lua']='dde11aef32f70e06fdf7ec5b7dedeafaad458e715a248bd525025280abdb4c7b',
  ['trials.lua']='cc9317c82ebc6dda22163de883b7484af8846c8035129eba2c4b103d8689d10e',
  ['capability.lua']='9026072c12645d8c1b2b48fbd4ff5e9aeb4df6c3ec77bb4fa8f74a08d8c9b5ca',
  ['maneuver.lua']='b2ebc764fa065f43f1f98e43e21c45017a5a8c303ab0b15452aeec9fbf5967d5',
  ['local_policy.lua']='02bb83b3d2fce76dcf615b9f9a118510fe3c7287e834989a3aae865fa06709c1',
  ['stint_log.lua']='0397bde36e82184a80dbb23eee53681828b22be5e69cbdd6792c32eaccf06f98',
  ['approach.lua']='cc21b2f5df4959ab931be76e37ddd40d3ee8540a510d094893758a91e18c7682',
  ['exploration.lua']='64d9d102c82da19be8656ec7e084541593f8987b4cdef4917f4b0643ade9f6f1',
  ['exit_response.lua']='82a08e0cbe6b3b8d6bc2fa426dd17dc07674afbdf03a3cb45ad7a9864358a058',
  ['axle_response.lua']='0609ea84056ce221564fa4f778113f7ae5588a9766e8e53c0a11a903231b711d',
  ['repeatability.lua']='5800c1e8abd43d0c86921466760723060ccc665c514b18ea6ef5d2772ce320f9',
  ['lap_clock.lua']='82eaa98cfe8b72a68b23d7b6a813792016110918d21b6a138c0798e8106d028c',
  ['practice.lua']='f87ac0dbe2a8a42b4076280cbff6c65d07a2f40c9571c399ec65e730c8d1ca72',
  ['pedal_search.lua']='21717e33774ffaade70733974179935b2ace532ec94932d288012cc436152a1f',
  ['line_search.lua']='51105bf84416b5e25bb59b6931bccd3998eb52d5a2e4560982b40988b8f70e08',
  ['lift_test.lua']='4ef2b4e20878f75c618f352e4d33dc822a98560d16c045d202dc9eb87e5f8165',
  ['sectors.lua']='c961bb0c44ae1a309a405e59fb5b7e81dd198061ff69e9aab73afa5ba40a7964',
  ['pedal_trace.lua']='ab51e0609dfc64feec3ee293149b5c7468bf94693127d2273d63ee65d3e7e19e',
  ['course.lua']='09b5eb34c61fbb8593b78142dd3f41bb7ad6e7cc68c6c3d9fb4bcb65c42d37d3',
  ['group_search.lua']='7c305182e12fdbaa5a08b8dd5491c4a4849f7cb62e7b8a63366ff7a203cf5e86',
  ['benchmark.lua']='4022420bf96d0f29c37de03758754a3789517f90db3ec5882b8a5bc37e122434',
  ['axle_budget.lua']='07159de8b1f2ea38d0b2194170443cc5640ce96a9124fb97eb5a84f9aab3ba72',
  ['tyre_state.lua']='166f957a3a81a92d4522824064ad8adef513e635974208bcf3ac0c090d48eab3',
  ['protocol.lua']='18085327cafd67247f295f3c7c2ef164279ef20171ae847baca0a1fdb284a364',
  ['telemetry.lua']='544511404e61bc322e0eb5a6417bfa9515b5c78f63256f25184e131b1f3f52c7',
  ['wear_lab.lua']='9d88a2ce2d96b89cf4022f7d03ca927251b742df2e331996459a0751a7a2550b',
  ['test_queue.lua']='95a83d12f9134af50e01877cbb303d38ef4a287d83585b54c97da33a25c53a7d',
  ['practice_memory.lua']='a1dccc460be1afc935d0e31880a44e8a51155071670f6a5dc109f189f58e07f2',
  ['adaptive.lua']='25b147e0af9d2260bdbdfac5f7e8a31472965ab8a80f99d1ea3ae1e50bcc29a4',
  ['shadow.lua']='bbd2402c7586f4d81cd5f68c626b5c097983d190ebc400ce42d218bd24e628a4',
  ['shadow_weights.lua']='8738dfd147f17641e8f413f8497dec159038a5176ae91c9ef50a7f07c63efc2f',
  ['residual.lua']='d182bed3fbe00b16f737d4badc1023ac029f375659113b6eb8265ec283fc0cd5',
}
local function matches(path,expected)
  local raw=io.load(path)
  if not raw then return false end
  local hash=ac.checksumSHA256(raw)
  if not hash then return nil end
  if #hash==32 then hash=hash:gsub('.',function(c) return ('%02x'):format(c:byte()) end) end
  if #hash~=64 then return nil end
  return hash:lower()==expected
end
local function lane(file,pit)
  if not io.fileExists(file) then return '缺失' end
  if io.fileSize and (io.fileSize(file) or 0)>16*1024*1024 then return '过大' end
  local data=io.load(file)
  if not data then return '不可读' end
  if not pit then return Pit.checkMain(data) end
  Pit.decode(data)
  return '通过'
end
local function check(file,pit)
  local ok,result=pcall(lane,file,pit)
  return ok and result or '格式'
end
local function names(path)
  local entries=io.scanDir(path)
  local result={}
  for _,name in ipairs(entries) do
    if not name:find('[/\\:]') and name~='.' and name~='..' then result[#result+1]=name end
  end
  table.sort(result)
  return result
end
local function scan(s)
  local root=ac.getFolder(ac.FolderID.ACAppsLua)..'/AIDriver/'
  for file,digest in pairs(files) do
    local ok,match=pcall(matches,root..file,digest)
    s.checked=s.checked+1
    if not ok or match==nil then s.unknown=s.unknown+1
    elseif not match then s.changed[#s.changed+1]=file end
    coroutine.yield()
  end
  local tracks=ac.getFolder(ac.FolderID.ContentTracks)
  local function layout(key)
    local path=tracks..'/'..key..'/ai/'
    local main=check(path..'fast_lane.ai',false)
    coroutine.yield()
    local pit=check(path..'pit_lane.ai',true)
    s.n=s.n+1
    if main=='通过' and pit=='通过' then s.good=s.good+1
    else s.bad[#s.bad+1]={key=key,main=main,pit=pit} end
    coroutine.yield()
  end
  for _,id in ipairs(names(tracks)) do
    local uiDir=tracks..'/'..id..'/ui'
    if io.dirExists(uiDir) then
      if io.fileExists(uiDir..'/ui_track.json') then layout(id) end
      for _,variant in ipairs(names(uiDir)) do
        if io.fileExists(uiDir..'/'..variant..'/ui_track.json') then layout(id..'/'..variant) end
      end
    end
    coroutine.yield()
  end
  s.finished=true
end

function E.run(d)
  if not d.parked then return end
  E.refresh(d)
  local s={checked=0,total=0,unknown=0,changed={},n=0,good=0,bad={}}
  for _ in pairs(files) do s.total=s.total+1 end
  d.scan=s
  s.worker=coroutine.create(function() scan(s) end)
end
function E.tick(d,parked,dt,tab)
  d.parked=parked
  if not parked then d.axes,d.wait=nil,0 return end
  if tab==1 then
    if not d.template then E.refresh(d) end
    d.wait=(d.wait or 0)-(dt or 0)
    if d.wait<=0 then
      local ok,readable=pcall(axes)
      d.axes=ok and readable or '未能读取'
      d.wait=.5
    end
  end
  local s=d.scan
  if not s or not s.worker or tab~=4 then return end
  local ok=coroutine.resume(s.worker)
  if not ok or s.finished then s.worker=nil s.failed=not ok end
end
return E
