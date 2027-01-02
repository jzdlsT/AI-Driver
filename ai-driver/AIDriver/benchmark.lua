-- A test has fresh in-memory learning state. Reports never feed the driver.
local Protocol=require('./protocol')
local B={version='0.7.7',budget=30}
local function clock(ms)
  if not ms then return '—' end
  ms=math.floor(ms+.5)
  return ('%d:%02d.%03d'):format(math.floor(ms/60000),math.floor(ms/1000)%60,ms%1000)
end
local function delta(ms) return ms and ('%+.3f s'):format(ms/1000) or '—' end
local function report(b)
  local rows={}
  local function add(k,v) rows[#rows+1]=k..'|'..tostring(v) end
  add('版本',B.version)
  if b.endReason then add('结束原因',b.endReason) end
  if b.spec then
    add('测试方案',b.spec.name)
    add('探索器',b.spec.fixed and '冻结' or b.spec.candidate and '连段试探' or '原版')
    add('胎损',b.wear.failed and '锁定失效' or b.wear.label)
    if b.wear.active then add('里程写入次数',b.wear.count) end
    if b.seed then add('车辆快照','#'..b.seed) end
    if b.savedCells then add('已存经验段',b.savedCells) end
    if b.restored then
      add('恢复经验段',b.restored)
      add('前五记忆启用',('%.1f s'):format(b.recallSeconds or 0))
      add('前五预判修正',('%.1f s'):format(b.gainSeconds or 0))
      add('前五踏板修正',('%.1f s'):format(b.pedalSeconds or 0))
      add('前五 − A 末五',delta(b.vsA))
      if not b.spec.loadOnly and (not b.loadComparison or b.vsB) then add('前五 − B1 前五',delta(b.vsB)) end
      add('差距 ≤ 2 秒',b.retention or '待验证')
    end
    if b.spec.id=='B1' and b.vsB then add('R − B1 前五',delta(b.vsB)) end
    if b.vsLoad then add('R − L 前五',delta(b.vsLoad)) end
    if b.spec.cold then
      if b.n>=5 then
        local first=0
        for j=1,5 do if b.clean[j] then first=first+b.clean[j] else first=nil break end end
        add('可比前五',clock(first and first/5))
      end
      if b.coldComparison and b.coldComparison.O and b.coldComparison.N then
        add('新 − 旧前五',delta(b.coldFirst))
        if not b.spec.short then
          add('新 − 旧末五',delta(b.coldLast))
          add('旧末五基准',clock(b.target))
          add('达标圈 旧 / 新',b.reached or '缺可比圈')
        end
      end
    end
    if b.outcome then add('快照状态',b.outcome) end
    if b.pair then add('B2 − B1',b.pair) add('配对圈数',b.pairsClean or 0) end
  end
  add('可比 / 时钟缺口圈',b.cleanN..' / '..b.gapLaps)
  if b.previewTime then
    add('动力学预判',('%.1f s'):format(b.previewTime))
    add('回油 / 松刹请求',('%d / %d'):format(b.pickupN,b.trailN))
    add('收益升挡请求',b.earlyN)
  end
  if b.errTime and b.errTime>0 then add('平均横偏',('%.2f m'):format(b.errSum/b.errTime)) end
  add('计时尝试',b.n..' / '..b.budget)
  add('有效 / 无效',b.valid..' / '..(b.n-b.valid))
  add('有效率',b.n>0 and ('%.1f%%'):format(b.valid*100/b.n) or '—')
  for _,i in ipairs(b.budget==10 and {1,5,10} or {1,5,10,b.budget}) do
    add('第 '..i..' 圈',b.n<i and '—' or b.laps[i] and clock(b.laps[i]) or '无效')
  end
  add('有效最快',clock(b.best))
  add('首圈至最快',delta(b.laps[1] and b.best-b.laps[1]))
  add('末五圈均值',clock(b.avg))
  add('末五圈标准差',b.sd and ('%.3f s'):format(b.sd/1000) or '—')
  add('最优连续五圈',clock(b.best5))
  add('保护 / 重复',b.guards..' / '..b.repeats)
  add('救援圈',b.rescue)
  add('纵向误差',b.samples>0 and ('%.3f m/s²'):format(b.mae) or '—')
  add('拟合样本',b.samples)
  if b.survey then add('采样完成段',b.survey) end
  add('已试 / 总弯组',b.started..' / '..(b.groups or '—'))
  add('可比弯组 / 形状数',b.compared..' / '..b.shapes)
  add('跨线可比次数',b.seam)
  add('局部可见 / 请求',b.observed..' / '..b.asked)
  add('无影响 / 指令微小',b.idle..' / '..b.flat)
  add('响应失配 / 延后',b.mismatch..' / '..b.deferred)
  add('指令 / 位移不足',b.command..' / '..b.motion)
  add('踏板不足 / 早停',b.pedal..' / '..b.released)
  add('走线锁定时长',('%.1f s'):format(b.lockSec))
  add('走线可比 / 胜',b.pairs..' / '..b.wins)
  add('未执行 / 失配',b.unseen..' / '..b.unmatched)
  add('中断 / 采纳',b.aborted..' / '..b.adopted)
  add('出房至并入',b.pitTime and ('%.2f s'):format(b.pitTime) or b.pit and '未并入' or '未从房出发')
  if b.changed then add('条件变动','不作对照') end
  if b.result=='完成' and b.samples==0 and not (b.spec and b.spec.fixed) then add('缺少标定','不作对照') end
  if b.disabled then add('学习中断','不作对照') end
  if b.previous then
    add('同档上次',b.previous.version)
    add('上次有效圈',b.previous.valid..' / '..b.budget)
    add('上次连续五圈',clock(b.previous.five))
    add('上次保护',b.previous.guards)
    add('上次最快',clock(b.previous.best))
    if b.result=='完成' and b.best and b.samples>0 and not b.changed and not b.disabled then
      add('最快差值',delta(b.best-b.previous.best))
    end
  end
  if b.grip then
    add('抓地复核 / 低抓圈',b.grip.review..' / '..b.grip.low)
    add('油门 / 制动往复',b.grip.g..' / '..b.grip.b)
    add('制动误差 · m/s²',b.grip.n>0 and ('%.2f'):format(b.grip.err/b.grip.n) or '等待样本')
    add('轴荷修正 / 松刹帧',b.grip.axle..' / '..b.grip.trim)
    if (b.grip.audited or 0)>0 then
      add('踏板核对时长',('%.1f s'):format(b.grip.audited))
      add('油 / 刹介入秒',('%.2f / %.2f'):format(b.grip.gTime,b.grip.bTime))
      add('等效全踏板秒',('%.3f / %.3f'):format(b.grip.gArea,b.grip.bArea))
    end
    add('回油修正帧',tostring(b.grip.reopen))
    add('换胎建议圈数',tostring(b.grip.pit))
  end
  if b.explore and b.explore.adaptive then require('./adaptive').report(b.explore,add) end
  if b.asked>0 then add('可观测率',('%.1f%%'):format(100*b.observed/b.asked)) end
  if b.shadowEnabled then
    if not b.observer or not pcall(b.observer.report,b.shadow,add) then add('旁路预测','不可用') end
  elseif b.shadowEnabled==false then add('旁路预测','关闭') end
  add('跨车迁移','待成对测试')
  return table.concat(rows,'\n')
end
function B.new()
  return {budget=B.budget,clean={},cleanN=0,gapLaps=0,n=0,valid=0,laps={},guards=0,repeats=0,rescue=0,pairs=0,wins=0,
    command=0,motion=0,pedal=0,released=0,lockSec=0,
    started=0,compared=0,shapes=0,seam=0,sites={},variants={},wrap={},evidence={},
    asked=0,observed=0,idle=0,flat=0,mismatch=0,deferred=0,
    unseen=0,unmatched=0,adopted=0,aborted=0,samples=0,mae=0,result='进行中'}
end
function B.open(storage)
  local fields={title='',rows='',state='',serial=0,series='',interrupted=''}
  for i=1,6 do fields['done'..i]='' end
  local ok,db=pcall(storage,fields,'benchmark1:last:')
  if ok and db then return db end
end
-- Run-local counters live in B.new. Only immutable report strings go into
-- the recent list. Keep completed runs even after repeated aborted starts.
local function remember(db)
  if not db or db.rows=='' or db.serial<=0 then return end
  local state=db.state=='进行中' and '未完成' or db.state
  local item=table.concat({db.serial,state,db.title,db.rows},'\n')
  if state=='完成' then
    if db.done1==item then return end
    for i=6,2,-1 do db['done'..i]=db['done'..(i-1)] or '' end
    db.done1=item
  else db.interrupted=item end
end
function B.history(db)
  local result={}
  if not db then return result end
  local function unpackRow(s)
    if not s then return end
    local id,state,title,rows=s:match('^(%d+)\n([^\n]+)\n([^\n]*)\n(.+)$')
    if not id then return end
    result[#result+1]={id=tonumber(id),state=state,title=title,rows=rows,live=false,
      label='#'..id..'  '..(rows:match('测试方案|([^\n]+)') or '常规测试')..' · '..state}
  end
  -- Called only on plugin load or after the controls have been released.
  -- The legacy last slot also recovers a crash at the last saved lap.
  local ok=pcall(remember,db)
  if ok then
    unpackRow(db.interrupted)
    for i=1,6 do unpackRow(db['done'..i]) end
    table.sort(result,function(a,b) return a.id>b.id end)
  end
  if not result[1] and db.rows~='' then result[1]=B.view(nil,db) end
  return result
end
function B.prepare(b,db,storage,profile,condition,pit,log)
  b.db,b.log,b.pit=db,log,pit
  b.title=profile..' '..(b.condition or condition)..(b.spec and ' '..b.spec.id..(b.seed and '#'..b.seed or '') or '')
  b.id=db and db.serial+1 or 1
  if db then db.serial=b.id end
  local ok,prior=pcall(storage,{best=0,version='',valid=0,five=0,guards=0},'benchmark1:ref:'..b.title)
  if ok and prior then
    b.ref=prior
    if prior.best>0 then b.previous={best=prior.best,version=prior.version,valid=prior.valid,
      five=prior.five>0 and prior.five or nil,guards=prior.guards} end
  end
  log(('start v=%s run=%d budget=%d cold=%d profile=%s'):format(B.version,b.id,b.budget,b.seed and 0 or 1,b.title))
  B.save(b)
end
function B.save(b)
  b.rows=report(b)
  if b.db then
    local series={}
    for i=1,b.n do series[i]=tostring(b.laps[i] or 0)..(b.clean[i] and '' or '*') end
    b.db.title,b.db.rows,b.db.state,b.db.series=b.title,b.rows,b.result,table.concat(series,',')
  end
end
-- Count requested corrections separately from their downstream authority.
function B.response(b,d,dt)
  if not b or b.result~='进行中' or d.pit or d.recovery or d.finishing or dt<=0 or dt>.12 then return end
  if b.n<5 and d.recalled and d.practice==d.recalled.practice then
    b.recallSeconds=(b.recallSeconds or 0)+dt
    if (d.constraintGain or 1)>1.00001 then b.gainSeconds=(b.gainSeconds or 0)+dt end
    if d.pedal063 then b.pedalSeconds=(b.pedalSeconds or 0)+dt end
  end
  local a=d.axles
  b.previewTime=(b.previewTime or 0)+(a and a.forecast and dt or 0)
  b.pickupN=(b.pickupN or 0)+(a and a.forecast and (a.feedGas or 0)>.001 and 1 or 0)
  b.trailN=(b.trailN or 0)+(a and a.forecast and (a.feedBrake or 0)>.001 and 1 or 0)
  b.earlyN=(b.earlyN or 0)+(d.paidShift and 1 or 0)
end
function B.note(b,msg)
  if not b or b.result~='进行中' then return end
  if msg:match('^guard at=') then
    b.guards=b.guards+1
    if (tonumber(msg:match('hit=(%d+)')) or 0)>1 then b.repeats=b.repeats+1 end
  elseif msg:match('^survey ') then
    b.survey=msg:match('ready=(%d+/%d+)')
  elseif msg:match('^course groups=') then
    b.groups=tonumber(msg:match('groups=(%d+)'))
  elseif msg:match('^detail ') or msg:match('^practice asked=') then
    local detail=msg:match('^detail ')
    if detail then b.lockSec=b.lockSec+(tonumber(msg:match('lockSec=([%d.]+)')) or 0) end
    for key,value in msg:gmatch('(%a+)=(%d+)') do
      if detail and (key=='idle' or key=='flat' or key=='mismatch' or key=='deferred')
          or not detail and (key=='asked' or key=='observed') then
        b[key]=b[key]+tonumber(value)
      end
    end
  elseif msg:match('^group ') then
    local id,variant=msg:match('reference=(%d+) shape=(%d+)')
    if id then
      if not b.sites[id] then b.started=b.started+1 b.sites[id]=true end
      if not b.variants[variant] then b.shapes=b.shapes+1 b.variants[variant]=true end
      b.wrap[id]=msg:match('wrap=true')
    end
    local t=msg:match('result=(%w+)')
    if t=='win' or t=='hold' then
      b.pairs=b.pairs+1
      local site=msg:match('id=(%d+)')
      if site and not b.evidence[site] then b.compared=b.compared+1 b.evidence[site]=true end
      if b.wrap[site] then b.seam=b.seam+1 end
      if t=='win' then b.wins=b.wins+1 end
    elseif t=='unobserved' then
      b.unseen=b.unseen+1
      local why=msg:match('cause=(%w+)')
      if why=='command' or why=='motion' or why=='pedal' then b[why]=b[why]+1 end
    elseif msg:match('^group released=') then b.released=b.released+1
    elseif t=='unmatched' then b.unmatched=b.unmatched+1
    elseif t=='interrupted' then b.aborted=b.aborted+1
    elseif msg:match(' adopted=') then b.adopted=b.adopted+1 end
  elseif msg:match('^disabled ') or msg:match('^interrupt reason=profile .*disabled=true') then b.disabled=true end
end
function B.grip(b,t)
  if b.result~='进行中' then return end
  local r=b.grip or {review=0,low=0,g=0,b=0,pit=0,axle=0,trim=0,reopen=0,n=0,err=0}
  b.grip=r
  for _,k in ipairs({'audited','gTime','gArea','bTime','bArea'}) do r[k]=(r[k] or 0)+(t.stats[k] or 0) end
  if t.mode=='low' then b.changed=true end
  r.axle,r.trim,r.reopen=r.axle+t.stats.adjusted,r.trim+t.stats.trimmed,r.reopen+t.stats.softened
  r.review,r.low=r.review+(t.review and 1 or 0),r.low+(t.mode=='low' and 1 or 0)
  r.g,r.b=r.g+t.stats.flips,r.b+t.stats.brakes
  r.pit=r.pit+(t.suggest and 1 or 0)
  r.n,r.err=r.n+t.stats.n,r.err+(t.stats.err or 0)*t.stats.n
end
function B.lap(b,number,ms,timed,rescue,model,eligible)
  if b.result~='进行中' or number~=b.n+1 or number>b.budget then return end
  if b.gapThis then b.gapLaps=b.gapLaps+1 end
  if timed and ms>0 and not rescue and eligible~=false and not b.gapThis then
    b.clean[number],b.cleanN=ms,b.cleanN+1
  end
  b.gapThis=nil
  b.n=number
  if timed and ms>0 then
    b.laps[number]=ms
    b.valid=b.valid+1
    b.best=math.min(b.best or ms,ms)
  end
  if rescue then b.rescue=b.rescue+1 end
  b.avg,b.sd=nil,nil
  if number>=5 then
    local s,q=0,0
    for i=number-4,number do
      local v=b.laps[i]
      if not v then s=nil break end
      s,q=s+v,q+v*v
    end
    if s then
      b.avg=s/5
      b.sd=math.sqrt(math.max(0,q/5-b.avg*b.avg))
      b.best5=math.min(b.avg,b.best5 or b.avg)
    end
  end
  b.samples,b.mae=model.n,model.mae
  b.log(('lap run=%d attempt=%d valid=%d ms=%d best=%d five=%.2f guard=%d repeatGuard=%d samples=%d mae=%.4f'):format(
    b.id,b.n,b.valid,b.laps[b.n] or 0,b.best or 0,b.avg or 0,b.guards,b.repeats,b.samples,b.mae))
  if number==b.budget then B.close(b,'budget') else B.save(b) end
end
function B.close(b,why)
  if not b or not b.log or b.result~='进行中' then return end
  b.endReason=({budget='达到目标圈数',['Parked in pits']='已停稳回房',['Emergency manual']='紧急手动',
    ['Session reset']='场次重置',['Enter cockpit']='驾驶状态中断',['Car reset']='车辆重置',
    ['手动  /  Hidden']='主窗口关闭',['Closed']='插件关闭'})[why]
    or tostring(why or '未记录'):gsub('[|\r\n]',' ')
  b.result=b.n==b.budget and '完成' or '中断'
  if b.spec and not pcall(Protocol.finish,b) then b.outcome='对照存档错误' b.disabled=true end
  B.save(b)
  b.log(('end run=%d reason=%s state=%s %s'):format(b.id,why,b.result,b.rows:gsub('\n',' ')))
  if b.ref and b.result=='完成' and b.best and b.samples>0 and not b.changed and not b.disabled then
    b.ref.valid,b.ref.five,b.ref.guards=b.valid,b.best5 or 0,b.guards
    b.ref.best,b.ref.version=b.best,B.version
  end
end
function B.view(b,db)
  local r=b or db
  if not r or not r.rows or r.rows=='' then return end
  local state=b and b.result or r.state
  if not b and state=='进行中' then state='未完成' end
  return {title=r.title,state=state,rows=r.rows,live=b~=nil}
end
return B
