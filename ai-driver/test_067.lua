package.path='./AIDriver/?.lua;'..package.path
local S=require('./sectors')
local T=require('./pedal_trace')
local a=S.new('ks_zandvoort')
local car=setmetatable({isLapValid=true},{__index=function(_,k) error('unexpected input '..k) end})
local function tick(i,ms)
  car.splinePosition,car.lapTimeMs=i/1000,ms or 120*i
  S.update(a,car,i==0,false,false,true)
end
local function cross(ms,valid)
  car.previousLapTimeMs=ms
  S.update(a,car,false,true,valid,true)
end
for i=0,999 do
  tick(i)
  if i==100 then assert(S.view(a).rows[1].ms==12000) end
  if i==500 then assert(S.view(a).rows[2].ms==3120) end
end
cross(120000,true)
assert(a.n==3 and a.best==120000 and a.pb[2]==28920 and a.pb[3]==34200)
for i=1,999 do
  tick(i,119*i)
  if i==600 then
    local v=S.view(a)
    assert(v.custom and v.rows[2].current and v.rows[1].shade=='purple')
    assert(v.rows[2].shade=='green' and math.abs(v.rows[2].delta+126)<.01)
    assert(math.abs(v.delta+600)<.01 and v.rows[3].ms==34200)
  end
end
cross(119000,false)
assert(a.best==120000 and not a.last[1] and a.pb[2]==28920)
for i=1,999 do if i<470 or i>490 then tick(i) end end
assert(not S.view(a).rows[2].ms)
cross(120000,true)
assert(not a.last[1] and a.pb[1]==56880)
local h=T.new()
for i=1,500 do T.sample(h,.05,i/500,0) end
local last,n=0,0
T.each(h,function(x,g,b) assert(x>=last and x<=1 and g>=.79 and b==0) last=x n=n+1 end)
assert(last==1 and n>=99 and n<=101 and h.count==T.capacity)
T.sample(h,1,0,1)
assert(h.count==1)
T.sample(h,0,0,0,true)
assert(h.count==0)
print('PASS live split, delta, invalidation, missing gate and pedal history')

local H=require('./handover')
local h=H.new()
h.mode='seamless'
H.yieldCar(h,true,true)
local p={turn=0,gas=0,brake=0}
local ready,why=H.resume(h,p,false,.02,'车头未对正')
assert(not ready and why=='车头未对正')
p.gas=.06
ready,why=H.resume(h,p,true,.02)
assert(not ready and why=='请松油门')
p.gas=0
for i=1,62 do assert(not H.resume(h,p,true,.02)) end
assert(H.resume(h,p,true,.02))
local t={n=20,p={}}
for i=0,19 do t.p[i]={x=i*1.8,z=0} end
local _,dist=H.project(t,.5,{x=20.4,z=2.9})
assert(math.abs(dist-2.9)<.001)
local C=require('./controls')
local axes={[0]=.5,[2]=0,[5]=0}
ac={INIConfig={controlsConfig=function() return {get=function(_,section,k)
  if k=='INPUT_METHOD' then return 'WHEEL' end
  if k=='JOY' then return 0 end
  return ({STEER=0,THROTTLE=2,BRAKES=5})[section]
end} end},getJoystickName=function() return 'Wheel' end,
getJoystickInstanceGUID=function() return 'test' end,
getControllerSteerValue=function() return 0 end,
getJoystickAxisValue=function(_,k) return axes[k] end}
local device=assert(C.calibrate({gas=0,brake=0}))
axes[0]=.4
local a=C.read(device)
assert(math.abs(a.signed+.2)<.001 and a.turn>.19)
axes[5]=.2
assert(H.touch(h,C.read(device),.01))
ac.getJoystickInstanceGUID=function() return 'other' end
assert(not C.read(device))
print('PASS handover blockers, line projection, raw steering, brake and disconnect')
