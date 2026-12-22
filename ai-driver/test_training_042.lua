-- Actual application callbacks, no game writes or shared profile.
package.path='./AIDriver/?.lua;'..package.path
gt,manual,runs,slug=true,true,trainingRuns or 6,'training-042'
for _,policy in ipairs({'entry','rollout'}) do
  for _,fixed in ipairs({false,true}) do
    local decisions,saves,rows,learned,seen=0,0,{},false,false
    function trainingTest(ac,ui,car,sim)
      local storage={}
      sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
      car.tractionControlMode,car.absMode=3,3
      ac.getTyresName=function() return 'M' end
      ac.storage=function(layout,key)
        if layout.mode then layout.mode,layout.policy,layout.goal='training',policy,runs-1 end
        storage[key]=storage[key] or layout
        return storage[key]
      end
      ui.inputText=function(_,value) return value end
      ui.checkbox=function(label) return fixed and label:find('冻结')~=nil end
      local log=ac.log
      ac.log=function(msg)
        log(msg)
        if msg:find('adaptation '..(fixed and 'frozen' or 'search')) then seen=true end
        if msg:find('AD40|ROW|',1,true) then rows[car.lapCount]=true end
        if msg:find('CROSS count=') then print(policy,fixed and 'frozen' or 'adaptive',msg) end
        if msg:find('search decision=') then
          decisions=decisions+1
          if msg:find('decision=probe') then learned=true end
          print(policy,msg)
        elseif msg:find('memory saved samples=') then saves=saves+1
        elseif msg:find('CROSS count=') and fixed then
          assert(msg:find('pace=0.920 used=0.920',1,true) and msg:find('memory=skipped'))
        end
      end
    end
    require('./observer').resetBudget()
    dofile('benchmark.lua')
    assert(seen)
    assert(decisions==(fixed and 0 or runs-1))
    if fixed then assert(trainingResult and saves==0) else assert(learned and saves>0) end
    if trainingRuns==13 then assert(trainingResult,'long stint had an invalid lap') end
    for i=0,runs-1 do assert(rows[i],'missing samples, lap '..i) end
  end
end
