-- Characterize 0.6.1 without changing the installed or packaged driver.
-- Run from ai-driver. This uses synthetic events, no game or human records.
package.path='./AIDriver/?.lua;'..package.path
local T=require('./trials')
local R=require('./response')
local A=require('./approach')
local function incidentPair(a,b)
  local t=T.new(1000,'synthetic',function() end)
  local model=R.new()
  T.cross(t,model,false,15)
  for _,reason in ipairs({a,b}) do
    assert(t.ready)
    T.abort(t,reason)
    T.cross(t,model,false,14)
  end
  local lost=0
  while not t.ready and lost<4 do
    lost=lost+1
    T.cross(t,model,true,14-lost)
  end
  assert(t.ready)
  print(a,b,'clean laps until ready',lost)
  return lost
end
assert(incidentPair('invalid-lap','invalid-lap')==2)
assert(incidentPair('invalid-lap','rescue')==2)
assert(incidentPair('rescue','rescue')==2)
assert(incidentPair('clock-gap','invalid-lap')==0)
local function repeatRecovery(at)
  local d={t={length=2000},time=30,lap=1,recovery={}}
  local c={s=.2}
  assert(not A.repeatStop(d,c))
  d.recovery=nil
  assert(not A.repeatStop(d,c))
  d.time,d.lap,d.recovery,c.s=130,2,{},at
  return A.repeatStop(d,c)
end
assert(repeatRecovery(.21) and not repeatRecovery(.65))
print('0.6.1 global trial cooldown and local repeated recovery stop reproduced')
