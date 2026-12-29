package.path='./AIDriver/?.lua;'..package.path
local P=require('./pit_exit')
local G=require('./group_search')
local L=require('./line_search')
local B=require('./benchmark')
local Learn=require('./practice')
local road={}
for i=0,450 do road[i+1]={x=i,z=0,s=i,y=0} end
local cfg={wheelbase=2.65,lock=.49,adaptiveLaunch=true,halfLength=2.5,halfWidth=1}
local c={x=0,z=0,fx=1,fz=0,y=.45,gear=1,limitKmh=80,v=0,inPit=true}
local pit=assert(P.begin(road,c))
-- A downward view axis falsely hits even flat ground. Check the new
-- probe against a sloped, banked surface and a side-only obstruction.
local function terrain(pitch,wall,fault)
  local calls=0
  local function cast(x,y,z,dx,dy,dz,len)
    calls=calls+1
    assert(math.abs(dx*dx+dy*dy+dz*dz-1)<.00001)
    local floor=pitch*x+.04*z-.45
    if dy==-1 then
      if fault=='missing' then return -1 end
      if fault=='steep' then return y-floor,.6 end
      if fault=='step' and x>5 then return y-floor-1.6,1 end
      if y>=floor and y-len<=floor then return y-floor,.99 end
      return -1
    end
    assert(math.abs(y-floor-.30)<1e-6)
    assert(math.abs(dy-dx*pitch-dz*.04)<1e-6)
    if fault=='invalid' then return 0/0 end
    if fault=='crest' then return len/2,.98 end
    if wall and z<-.5 and x<=wall and x+len*dx>=wall then return (wall-x)/dx,0 end
    return -1
  end
  local h,k,why=P.scan(P.terrainRay(cast),cfg,pit,c,74)
  assert(calls<=57)
  return h,k,why
end
for _,slope in ipairs({-.11,0,.08}) do
  local h,k=terrain(slope)
  assert(h>=73.99 and k=='clear')
  local front,kind=terrain(slope,26)
  assert(kind=='hit' and math.abs(front-23.5)<.001)
end
for event,reason in pairs({missing='no-floor',steep='slope',step='grade',crest='crest',invalid='signal'}) do
  local h,k,why=terrain(0,nil,event)
  assert(h<5 and k=='unknown' and why==reason,event)
end
local old=P.scan(function(x,z,dx,dz,len)
  local hit=(.45-.035*x)/.035
  if hit>=0 and hit<=len then return hit,1 end
  return -1
end,cfg,pit,c,74)
assert(old<11)
print('PASS pit bank, grade, obstacle, dropout, hidden crest and pitch regression')

-- Keep a clean physical trajectory while the command changes sign
-- because the preview is already aimed at the opposite lobe.
local track={length=1720,n=860,p={}}
for j=0,859 do track.p[j]={freeLo=-3,freeHi=3,k=0} end
local function start()
  local stats=B.new()
  local m=Learn.new(track.length,function(msg) B.note(stats,msg) end,track)
  local g={id=2,first=2,last=7,age=9,visits=0,start=172,span=516,
    anchors={{first=3,last=5,sign=1,peak=4}}}
  m.groups,m.round={g},4
  return m,g,stats
end
local function drive(m,remaining,reason)
  for i=0,m.n-1 do
    for j=0,19 do
      local x=(i+(j+.5)/20)*86
      local y=L.shape(m,x)
      Learn.sample(m,{distance=x,time=m.round*86+x/20,speed=20,offset=reason=='motion' and 0 or y,
        lineRequest=-y,lineOffset=reason=='command' and 0 or -y,steer=.02,
        gas=1,observedGas=1,brake=0,observedBrake=0,left=3,right=3,heading=0})
    end
  end
  Learn.cross(m,remaining)
end
for _,reason in ipairs({'motion','command','ok'}) do
  local m,g,b=start()
  drive(m,12)
  local id=m.route.path.variant
  for i=1,5 do
    drive(m,12-i,reason)
    if i==3 then assert(m.route.path.variant==id and not g.accepted) end
  end
  assert(not g.accepted and b.lockSec>170 and b.lockSec<173)
  assert(m.route and m.route.path.variant~=id and m.route.phase==1 and m.route.count==0)
  if reason=='ok' then assert(b.pairs==2 and b.unseen==0 and b.released==0)
  else assert(b.pairs==0 and b.unseen==2 and b[reason]==2 and b.released==1) end
end
local m,g,b=start()
for j=5,2,-1 do drive(m,j,'motion') end
assert(b.unseen==1 and not m.route and not g.accepted)
print('PASS preview alignment, motion/command split, local lock time, retry and budget')
