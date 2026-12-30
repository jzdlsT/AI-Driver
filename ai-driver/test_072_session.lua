-- No game IO. Three fresh cockpit sessions, one isolated experiment store.
package.path='./AIDriver/?.lua;'..package.path
local P=require('./protocol')
local bank,dirs,files={},{},{}
local saves,frames,ends=0,0,0
for index=1,3 do
  local mode=P.modes[index]
  P.select=function() return mode end
  local report,started=nil,false
  learningFixture={tick=function() end,setup=function(api,sim)
    local get=api.storage
    sim.tyreConsumptionRate=0
    api.storage=function(layout,k)
      assert(not k:match('^lab05') and not k:match('^trial062:') and not k:match('^group068:'))
      if k:match('^exp072:') then bank[k]=bank[k] or layout return bank[k] end
      local db=get(layout,k)
      if k=='benchmark1:last:' then report=db end
      return db
    end
    api.FolderID={AppDataLocal=28}
    api.getFolder=function(id) assert(id==28) return 'test' end
    io.dirExists=function(k) return dirs[k] end
    io.createDir=function(k) assert(not dirs[k]) dirs[k]=true return true end
    io.save=function(path,raw,temp)
      assert(temp and path:match('^test/AI%-Driver/telemetry/'))
      if path:match('/%d+%.csv$') then
        assert(not files[path])
        files[path]=true
        frames=frames+select(2,raw:gsub('\n',''))-1
      end
      if path:match('/end.txt$') then ends=ends+1 end
      saves=saves+1
      return true
    end
    ui.button=function(label)
      if not started and label:find('Benchmark') then started=true return true end
    end
    local sink=api.log
    api.log=function(msg)
      if msg:find('AD telemetry unavailable',1,true) or msg:find('ADBench end',1,true) then print(msg) end
      sink(msg)
    end
  end}
  arg={'compare','wide','high',mode.fixed and 'fixed' or 'self','summary',tostring(mode.laps+1)}
  dofile('test_loop_050.lua')
  assert(report.state=='完成' and report.rows:find('已试 / 总弯组|0 /'))
  if index==1 then assert(report.rows:find('已保存 #'))
  elseif index==2 then assert(report.rows:find('待另一组'))
  else assert(report.rows:find('配对圈数|5')) end
  assert(ends==index and frames>0)
  print('PASS integrated',mode.id,frames,saves,ends)
end
