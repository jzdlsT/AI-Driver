-- The other three protocols. Run separately from short smoke tests.
package.path='./AIDriver/?.lua;'..package.path
local P=require('./protocol')
local reports={}
for _,i in ipairs({6,4,5}) do
  local mode=P.modes[i]
  local armed=true
  P.select=function() return mode end
  learningFixture={tick=function() end,setup=function(api,sim)
    local get=api.storage
    sim.tyreConsumptionRate=1
    api.storage=function(layout,key)
      assert(not key:find('^exp073:') and not key:find('^lab05'))
      if key=='benchmark1:last:' then
        reports[key]=reports[key] or layout
        return reports[key]
      end
      return get(layout,key)
    end
    ui.button=function(label)
      if armed and label:find('Benchmark') then armed=false return true end
    end
  end}
  arg={'compare','wide','high',mode.fixed and 'fixed' or 'self','summary',tostring(mode.laps+1)}
  dofile('test_loop_050.lua')
  local db=reports['benchmark1:last:']
  assert(db.state=='完成' and db.rows:find(mode.name,1,true))
  assert(db.rows:find('计时尝试|'..mode.laps..' / '..mode.laps,1,true))
  assert(select(2,db.series:gsub(',',''))==mode.laps-1)
  assert(db.done1:find(mode.name,1,true))
  if mode.fixed then assert(db.rows:find('拟合样本|0',1,true)) end
  print('PASS integrated',mode.id,db.serial,mode.laps)
end
local h=require('./benchmark').history(reports['benchmark1:last:'])
assert(#h==3 and h[1].id==3 and h[2].id==2 and h[3].id==1)
print('PASS historical runs after three protocol changes')
