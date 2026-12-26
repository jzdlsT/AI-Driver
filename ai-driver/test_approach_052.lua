-- Exercise the real controller on a synthetic straight ending at a bend.
-- The lateral model has a delayed yaw response and finite combined grip.
local base=arg[1]=='old'
package.path=(base and '../build/ai/base052/' or './')..'AIDriver/?.lua;'..package.path
local D=require('./driver')
local Response=require('./response')
local mode=arg[1] or 'new'
if not base then
  local A=require('./approach')
  local guide=A.guide
  if mode=='brake' or mode=='damp' then
    A.guide=function(d,c,i,dt,normal)
      guide(d,c,i,dt,normal)
      d.look=normal
      return normal
    end
  end
  if mode=='brake' or mode=='view' then A.damp=function(_,_,_,demand) return demand end end
  if mode~='brake' and mode~='new' then A.feedback=function() return 0 end end
end
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
local function run(v0,gain,lag,hz,sign,grip)
  local t={n=900,length=1800,step=2,policy='self',dash={model=Response.new()},p={},
    vehicle={wheelbase=2.65,lateral=6.6,braking=11.5,lock=.5,understeer=.00032,thrust=5.8}}
  for i=0,t.n-1 do
    local s=i*2-640
    local u=max(0,s)/42
    t.p[i]={x=min(s,0)+42*math.sin(u),z=42*(1-math.cos(u)),ds=2,
      k=s>=0 and 1/42 or 0,turn=s>=0 and 1/42 or 0,slope=0}
  end
  local d=D.new(t)
  local c={x=-510,z=.14*sign,v=v0,slip=0,grip=1,out=0,spin=0,gear=5,lat=0}
  local dt,h,yaw,peak,swaps,side,lost=1/hz,0,0,0,0,0,0
  local maxError,energy=0,0
  while c.x< -25 and d.time<25 do
    c.fx,c.fz,c.s=math.cos(h),math.sin(h),(640+c.x)/1800
    c.gear=c.v>55 and 5 or c.v>40 and 4 or 3
    D.step(d,c,dt)
    if c.x< -70 then
      maxError=max(maxError,abs(d.error))
      peak=max(peak,abs(d.steer))
      if abs(d.steer)>.01 then
        if side*d.steer<0 then swaps=swaps+1 end
        side=d.steer
      end
    end
    if d.reserve and d.reserve< -4 and d.brake<.02 then lost=lost+dt end
    assert(d.brake*d.gas==0 and d.brake>=0 and d.brake<=1)
    local force=gain*c.v*c.v*math.tan(.5*d.steer)/2.65
    local aimed=max(-grip,min(grip,force))/max(1,c.v)
    yaw=yaw+(aimed-yaw)*(1-math.exp(-dt/lag))
    c.lat=c.v*yaw
    local avail=sqrt(max(0,grip*grip-c.lat*c.lat))
    c.v=max(0,c.v+dt*(min(5.8*d.gas,avail)-min(11.5*d.brake,avail)-.18-.00038*c.v*c.v-(1-d.gas)*c.v/(c.gear*24)))
    h=h+dt*yaw
    c.x,c.z=c.x+dt*c.v*math.cos(h),c.z+dt*c.v*math.sin(h)
    energy=energy+dt*abs(c.lat)
  end
  assert(c.x>=-25,'failed to reach test gate')
  return peak,swaps,maxError,lost,c.v*3.6,energy
end
local maxSteer,maxSwitch,maxErr,maxLoss,maxV,count=0,0,0,0,0,0
for _,v in ipairs({45,55,66}) do
 for _,gain in ipairs({.55,.95}) do
  for _,lag in ipairs({.09,.17}) do
   for _,hz in ipairs({30,60,120}) do
    for _,side in ipairs({-1,1}) do
     for _,grip in ipairs({9,14}) do
      local a,b,c,d,e,f=run(v,gain,lag,hz,side,grip)
      assert(f>=0 and e>0)
      maxSteer,maxSwitch,maxErr,maxLoss,maxV=max(maxSteer,a),max(maxSwitch,b),max(maxErr,c),max(maxLoss,d),max(maxV,e)
      count=count+1
     end
    end
   end
  end
 end
end
print('stress',mode,count,maxSteer,maxSwitch,maxErr,maxLoss,maxV)
if mode=='new' then
  assert(count==144 and maxSwitch==0 and maxErr<.20 and maxLoss<.05 and maxV<105)
end
