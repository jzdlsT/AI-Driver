-- Synthetic dynamic bicycle, SI. Independent axle slip and combined force
-- limits, load transfer, power interruption and steering/pedal delays.
package.path='./AIDriver/?.lua;'..package.path
local D=compare042 and require('./driver') or drivers['0.4.1']
drivers.entry,drivers.rollout=D,D
local names={'0.3.0','0.4.0-p1','entry','rollout'}
if compare042 then
  names={'old-entry','old-rollout','entry','rollout'}
  drivers['old-entry'],drivers['old-rollout']=drivers['0.4.1'],drivers['0.4.1']
end
local min,max,abs,sqrt,sin,cos=math.min,math.max,math.abs,math.sqrt,math.sin,math.cos
local function clamp(v,l,h) return min(h,max(l,v)) end
local cfg={wheelbase=2.67,lock=.279,understeer=.00032,halfWidth=1,drive='RWD',
  lateral=6.6,thrust=6.5,braking=10.6,launch=.33}
local track=D.build(length,function(s)
  return table.unpack(points[math.floor(s*#points+.5)%#points+1])
end,cfg)
local n=track.n
track.freeze=true
local f=assert(io.open('../build/ai/'..(quick and 'quick' or 'paired')..(compare042 and '-042.csv' or '-041.csv'),'w'))
f:write('policy,group,trial,lap,seconds,valid,exit_kmh,brakes,peak,p99_ms,spin,recovery_s,kink_brake,first_brake_s,peak_error,timeout_ticks,completed,gas_tv,brake_tv\n')
local function tyre(demand,normal,angle,stiffness)
  local x=clamp(demand,-.96*normal,.96*normal)
  local room=sqrt(max(.001,normal^2-x^2))
  local y=clamp(stiffness*angle,-room,room)
  if abs(angle)>.13 then y=y*max(.72,1-(abs(angle)-.13)) end
  return x,y
end
local function run(name,group,trial,start,stop,mu,v,lag,laps)
  local driver=drivers[name]
  track.policy=name:gsub('^old%-','')
  local gasTV,brakeTV=0,0
  local d=driver.new(track,.92)
  local dt=1/60
  local idx=math.floor(n*start)
  local a,b=track.p[idx],track.p[(idx+1)%n]
  local h=math.atan(b.z-a.z,b.x-a.x)
  local o=.28*sin(trial*1.9)
  local c={x=a.x-o*sin(h),z=a.z+o*cos(h),fx=cos(h),fz=sin(h),s=idx/n,
    slip=0,spin=0,out=0,v=v,grip=mu,lat=0,limiter=8000}
  local lateral,yaw,ax,steer,gas,brake,cut=0,0,0,0,1,0,0
  local gears={78,116,153,194,235,282}
  c.gear=1
  while c.gear<6 and v*3.6>gears[c.gear]*.94 do c.gear=c.gear+1 end
  d.gas=1
  local prev=idx/n
  local gate=stop
  local t,last,lap=0,0,laps==1 and 1 or 0
  local valid,braking,events,peak,spin,recovery,kink,onset,errorMax=true,false,0,0,false,0,0,-1,0
  local costs,slow={},0
  local function emit(ok,clock,complete)
    table.sort(costs)
    f:write(('%s,%s,%d,%d,%.4f,%d,%.3f,%d,%.3f,%.4f,%d,%.3f,%.3f,%.5f,%.3f,%d,%d,%.4f,%.4f\n'):format(
      name,group,trial,lap,clock-last,ok and 1 or 0,c.v*3.6,events,peak,costs[math.ceil(.99*#costs)] or 0,
      spin and 1 or 0,recovery,kink,onset,errorMax,slow,complete and 1 or 0,gasTV,brakeTV))
    f:flush()
  end
  while lap<=laps do
    c.rpm=max(1000,c.v*3.6/gears[c.gear]*8000)
    c.disconnected=t<cut
    local g0,b0=d.gas,d.brake
    local before=os.clock()
    driver.step(d,c,dt)
    local cost=(os.clock()-before)*1000
    gasTV,brakeTV=gasTV+abs(g0-d.gas),brakeTV+abs(b0-d.brake)
    costs[#costs+1]=cost
    if cost>1000*dt then slow=slow+1 end
    if d.brake>.05 and not braking then
      events,braking=events+1,true
      if onset<0 then onset=c.s end
    elseif d.brake<.01 then braking=false end
    if c.s>=.462 and c.s<.468 then kink=max(kink,d.brake) end
    peak,errorMax=max(peak,d.brake),max(errorMax,abs(d.error))
    if d.recovery then recovery=recovery+dt valid=false end
    if abs(lateral)>max(3,c.v*.27) then spin=true valid=false end
    if t-last>(laps==1 and 55 or 240) or recovery>5 or c.v<2 then
      while lap<=laps do
        if lap>0 then emit(false,t) end
        lap=lap+1
      end
      return
    end
    steer=steer+(d.steer-steer)*(1-math.exp(-dt/lag))
    gas=gas+(d.gas-gas)*(1-math.exp(-dt/.065))
    brake=brake+(d.brake-brake)*(1-math.exp(-dt/.045))
    if t>=cut then
      if c.gear<6 and c.rpm>7550 then c.gear,cut=c.gear+1,t+.13
      elseif c.gear>1 and c.v*3.6<gears[c.gear-1]*.76 then c.gear,cut=c.gear-1,t+.10 end
    end
    for sub=1,4 do
      local step=dt/4
      local V=max(2,c.v)
      local normal=10.3*mu
      local front=normal*clamp(.45-.115*ax/9.81,.27,.64)
      local drive=t<cut and 0 or gas*min(8.0,276/V)-(1-gas)*.32*c.rpm/6000
      local fa=.279*steer-math.atan((lateral+1.47*yaw)/V)
      local ra=-math.atan((lateral-1.2*yaw)/V)
      -- The same synthetic TC for every policy, reducing driven torque
      -- when the rear axle is already loaded laterally.
      drive=min(drive,(normal-front)*math.sqrt(max(.03,.94-(95*ra/(normal-front))^2)))
      local xf,yf=tyre(-7.7*brake,front,fa,67)
      local xr,yr=tyre(drive-5*brake,normal-front,ra,95)
      ax=xf+xr-.18-.00039*V^2
      c.lat=yf+yr
      lateral=lateral+(c.lat-V*yaw)*step
      yaw=yaw+(1.47*yf-1.2*yr)/1.54*step
      h=h+yaw*step
      c.fx,c.fz=cos(h),sin(h)
      c.v=max(0,c.v+(ax+yaw*lateral)*step)
      c.x,c.z=c.x+(c.fx*c.v-c.fz*lateral)*step,c.z+(c.fz*c.v+c.fx*lateral)*step
      c.spin=max(0,drive/(normal-front)-1)*.20
      c.lockSlip=max(0,7.7*brake/front-1,5*brake/(normal-front)-1)*.22
      c.slip=max(abs(fa)/.11,abs(ra)/.11,sqrt(c.lat^2+ax^2)/normal)
    end
    -- Gate timing on the common route. Apply two-wheel rule separately.
    local j=d.index
    local point=points[j+1]
    local nextPoint=points[(j+1)%n+1]
    local dx,dz=nextPoint[1]-point[1],nextPoint[2]-point[2]
    local e=((c.z-point[2])*dx-(c.x-point[1])*dz)/sqrt(dx*dx+dz*dz)
    local room=min(point[3]+e,point[4]-e)
    c.out=room<-.85 and 4 or (room<.85 and 2 or 0)
    if c.out>2 then valid=false end
    t=t+dt
    c.s=d.last/n%1
    local now=prev+(c.s-prev+.5)%1-.5
    if now>=gate then
      local clock=t-dt*(now-gate)/max(.000001,now-prev)
      if lap>0 then emit(valid,clock,true) end
      last,gate,lap=clock,gate+1,lap+1
      valid,events,peak,spin,recovery,kink,onset,errorMax=true,0,0,false,0,0,-1,0
      costs,slow,gasTV,brakeTV={},0,0,0
    end
    prev=now
  end
end
for i=1,(quick and 1 or 20) do
  for j=1,4 do
    local name=names[(i+j-2)%4+1]
    run(name,'T1',i,0,.15,1,58+2*sin(i),.066+.007*cos(i),1)
    run(name,'S',i,.435,.52,.91,24+sin(i),.074+.007*cos(i),1)
  end
end
for i=1,(quick and 1 or 3) do
  for j=1,4 do
    local name=names[(i+j-2)%4+1]
    run(name,'full',i,0,1,({1,.94,.86})[i],54,.06+i*.006,quick and 2 or 10)
  end
end
f:close()
