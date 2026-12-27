package.path='./AIDriver/?.lua;'..package.path
local T=require('./trials')
local R=require('./response')
local Archive=require('./stint_log')
local db=Archive.open(function(layout) return layout end,1,'test')
local logs={}
local function log(s) logs[#logs+1]=s Archive.note(db,s) end
local function count(pattern)
  local n=0
  for _,s in ipairs(logs) do if s:find(pattern) then n=n+1 end end
  return n
end
local function sample(i)
  return {time=i*.06,gear=3,speed=30,gas=.5,brake=0,steer=.01,drive=5,
    stop=10,drag=.5,status='ok',distance=i*1.8}
end
local t=T.new(1000,'test',log)
local m=R.new()
-- Missing enum, ordinary cockpit, inactive vehicle and blocked receiver.
T.gate(t,nil,.05,true)
assert(not t.paused)
for i=1,500 do T.gate(t,false,.05,false) end
assert(not t.stalled)
for i=1,500 do T.gate(t,false,.05,true) end
assert(t.stalled and count('health warning')==1 and db.db.events1:find('no%-new%-windows'))
for i=1,10 do T.gate(t,false,.06,true) T.frame(t,sample(i)) end
assert(t.short.samples>0 and t.usable>0 and not t.stalled and count('health recovered')==1)
local n=t.frames
for i=1,40 do
  T.gate(t,'camera',.05,true)
  T.frame(t,sample(10+i))
end
T.cross(t,m,true,6)
assert(not t.ready and not t.short.pending and t.frames==n)
T.gate(t,false,.05,true)
assert(count('pause begin reason=camera')==1 and count('pause end reason=camera seconds=2%.000')==1)
T.cross(t,m,true,5)
T.cross(t,m,true,4)
assert(count('discovery empty reason=insufficient%-frames')==1)
for i=1,50 do T.frame(t,sample(i)) end
T.cross(t,m,true,3)
assert(count('discovery empty reason=no%-eligible%-site')==1)
T.cross(t,m,true,2)
assert(count('discovery skipped reason=lap%-budget')==1)
T.gate(t,'camera',.1,true)
T.gate(t,'takeover',.1,true)
assert(t.disabled and not t.active and not t.short.pending)
-- A new activation may not inherit a stale pause, warning or comparison.
local nextRun=T.new(1000,'test',log)
T.gate(nextRun,false,.05,true)
assert(not nextRun.paused and not nextRun.stalled and not nextRun.active)
assert(nextRun.short.samples==0 and nextRun.frames==0)
T.cross(nextRun,m,false,5)
for i=1,30 do T.gate(nextRun,false,.06,true) T.frame(nextRun,sample(i)) end
assert(nextRun.short.samples>0 and nextRun.ready)
T.gate(nextRun,'finish',.1,true)
assert(nextRun.disabled and not nextRun.short.pending)
print('PASS 054 watchdog, archive, paused crossing, empty reasons, takeover and fresh activation')
