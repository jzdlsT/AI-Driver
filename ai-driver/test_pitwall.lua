-- No game process or device. Exercise the real in-plugin diagnostic steps.
package.path='./AIDriver/?.lua;'..package.path
ac={}
local E=require('./pitwall')
local P=require('./pit_exit')
local f=E.fuel(16,2,1,9)
assert(f.margin==-2 and f.laps==8)
assert(E.fuel(1,2,0,9).off and not E.fuel(1,2,0,9).laps)
assert(not E.fuel(12,0,1).per and not E.fuel(nil,1,1).per)
local s={n=3,pb={32000,40000},last={{ms=33100},{ms=40000}},best=100000}
assert(not E.times(s).ideal)
s.pb[3]=26500
local t=E.times(s)
assert(t.ideal==98500 and t.rows[1].loss==1100 and t.rows[2].loss==0 and not t.rows[3].loss)
local head=string.pack('<iiii',7,50,0,0)
local pit=string.pack('<iiii',7,10,0,0)
for i=1,10 do pit=pit..string.pack('<ffffi',i*5,0,0,0,i) end
for i=1,50 do
  local a=i*math.pi/25
  head=head..string.pack('<ffffi',100*math.cos(a),0,100*math.sin(a),0,i)
end
local function main(a)
  return head..string.pack('<i',50)..(string.rep('\0',20)..string.pack('<ff',a,5)..string.rep('\0',44)):rep(50)
end
assert(P.checkMain(main(5))=='通过' and P.checkMain(main(0))=='宽度')
assert(P.checkMain(head)=='缺段')
local files={['tracks/test/ui/ui_track.json']='{}',['tracks/test/ui/east/ui_track.json']='{}',
  ['tracks/test/ai/fast_lane.ai']=main(5),['tracks/test/ai/pit_lane.ai']=pit,
  ['tracks/test/east/ai/fast_lane.ai']=main(5),['tracks/test/east/ai/pit_lane.ai']='bad'}
local reads=0
ac.FolderID={CurrentTrackLayout='tracks/test',ACDocuments='docs',ACAppsLua='apps',ContentTracks='tracks'}
ac.getFolder=function(k) return k end
io.fileExists=function(path) return files[path]~=nil end
io.fileSize=function(path) return #(files[path] or '') end
io.load=function(path) reads=reads+1 return files[path] or 'changed' end
io.dirExists=function(path) return path=='tracks/test/ui' end
io.scanDir=function(dir) return dir=='tracks' and {'test','..'} or {'east','../escape'} end
ac.checksumSHA256=function() return ('0'):rep(64) end
local d={}
E.run(d)
assert(not d.scan and reads==0)
E.tick(d,true,.1,1)
assert(d.route and d.template=='不可读')
E.run(d)
local before=reads
for i=1,8 do E.tick(d,false,.1,4) E.tick(d,true,.1,2) end
assert(reads==before)
for i=1,150 do E.tick(d,true,.016,4) end
assert(d.scan.finished and d.scan.n==2 and d.scan.good==1 and d.scan.bad[1].pit=='格式')
assert(d.scan.total==56 and d.scan.checked==d.scan.total and #d.scan.changed==d.scan.total)
ac.INIConfig={load=function(path)
  return {get=function(_,_,key)
    if path:find('custom') and key=='TYRE_WEAR' then return 1 end
    return 0
  end}
end}
E.refresh(d)
assert(d.template=='1 项' and d.diffs[1].value=='0 / 1')
ac.hasTrackSpline=function() return true end
local car={isInPit=true,position={x=10,z=0},look={x=1,z=0},fuel=25,fuelPerLap=2.5,
           wheels={[0]={tyreCoreTemperature=80,tyrePressure=26}}}
local v=E.live(d,{fuelConsumptionRate=1},car,s,12)
assert(v.corners[1].temp==80 and v.corners[2].psi==nil and v.fuel.margin==-5)
assert(v.pit=='车位匹配')
car.look.x=-1
assert(E.live(d,{},car,s).pit=='未对准出口')
print('PASS pitwall: layouts, damaged routes, paused scans, fuel and sector references')
