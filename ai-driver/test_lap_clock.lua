package.path='./AIDriver/?.lua;'..package.path
local L=require('./lap_clock')
local function approach()
  return {lap=0,progress=777,awaitStart=true,startSpline=.9998},
    {s=.0001,v=60,forward=60}
end
local d,c=approach()
local length=4189.69
assert(L.start(d,c,0,.025,length))
d.progress=4966.9
local covered,attempt,full=L.finish(d,1,length)
assert(attempt and full and math.abs(covered-length)<1)
d.lastCross,d.lap=d.progress,1
d.progress=d.progress+length
covered,attempt,full=L.finish(d,2,length)
assert(full and attempt)
for _,flag in ipairs({'dirty','recovery','pit','mixed','finishing','gap','discontinuity'}) do
  d,c=approach() d[flag]=true assert(not L.start(d,c,0,.025,length))
end
d,c=approach() d.awaitStart=nil assert(not L.start(d,c,0,.025,length))
d,c=approach() c.forward=-10 assert(not L.start(d,c,0,.025,length))
d,c=approach() c.s=.03 assert(not L.start(d,c,0,.025,length))
d,c=approach() assert(not L.start(d,c,1,.025,length))
d,c=approach() assert(L.start(d,c,0,.025,length))
d.progress=780
assert(not select(2,L.finish(d,1,length)))
d,c=approach() d.progress=length
assert(not select(2,L.finish(d,1,length)))
d,c=approach() d.lastCross=0 d.progress=2*length
assert(not select(2,L.finish(d,2,length)))
print('PASS first hotlap, practice, delayed counter, discontinuity and recovery')
