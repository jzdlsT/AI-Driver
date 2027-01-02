-- Experiment identity and matched tests, independent of CSP.
local R=require('./response')
local F=require('./steering_response')
local Memory=require('./practice_memory')
local Practice=require('./practice')
local P={}
P.modes={
  {id='A',name='A · 参考线学习',laps=40,reference=true},
  {id='B1',name='B1 · 参考线复测',laps=10,reference=true,paired=true,fixed=true},
  {id='B2',name='B2 · 自主线复测',laps=10,paired=true,fixed=true},
  {id='C',name='C · 联合学习',laps=40},
  {id='C30',name='常规测试',laps=30},
  {id='A0',name='A0 · 不学习',laps=10,reference=true,fixed=true},
  {id='R',name='R · 局部记忆复测',laps=10,reference=true,paired=true,fixed=true,recall=true},
  {id='L',name='L · 仅恢复负荷',laps=10,reference=true,paired=true,fixed=true,recall=true,loadOnly=true},
  {id='O',name='O · 原探索器',laps=40,reference=true,cold=true,legacy=true},
  {id='N',name='N · 连段试探',laps=40,reference=true,cold=true,candidate=true},
  {id='O5',name='O5 · 原版短测',laps=5,reference=true,cold=true,legacy=true,short=true},
  {id='N5',name='N5 · 连段短测',laps=5,reference=true,cold=true,candidate=true,short=true}
}
P.labels={}
for i,s in ipairs(P.modes) do P.labels[i]=s.name..'  ·  '..s.laps..' 圈' end
function P.select(i)
  return P.modes[i or 5] or P.modes[5]
end

-- Write the versioned local record first, commit its ID with the vehicle
-- seed last. Mismatched IDs cannot start R. No fallback to training data.
function P.open(b,mode,storage,profile,condition,wear,gain)
  b.spec,b.budget,b.wear=mode,mode.laps,wear
  b.condition=condition..' wear='..wear.label
  if mode.id~='A' and not mode.paired then return true end
  local k='exp073:'..profile..':'..b.condition..(':ffb%.5f:'):format(gain or 0)
  local function open(key)
    return pcall(storage,{seed='',ref='',plan='',first='',local075=''},key)
  end
  -- Keep the pre-076 A snapshot intact when starting a new A series.
  local ok,db=open('exp076:'..k)
  if ok and db and mode.paired and db.seed=='' then
    -- Store new B results separately even if they refer to a legacy A.
    b.results=db
    ok,db=open(k)
  end
  if not ok or not db then return nil,'对照存档不可用' end
  b.bank=db
  if not mode.paired then return true end
  if type(db.seed)~='string' then return nil,'需同条件 A 组' end
  local id,s,w=db.seed:match('^(%d+);([^;]+);([^;]+)$')
  if not id then return nil,'需同条件 A 组' end
  local r,f=R.decode(s),F.decode(w)
  if not id or not r or not f or r.n==0 then return nil,'需同条件 A 组' end
  if mode.recall then
    local key,tail,raw=(db.local075 or ''):match('^(%d+);(%d+);(.+)$')
    if key~=id or not tonumber(tail) then return nil,'请先完成新版 A 组' end
    b.accepted,b.tail,b.localOriginal=raw,tonumber(tail),db.local075
  end
  b.seed,b.model,b.wheel,b.original=id,r,f,db.seed
  return true
end
function P.load(b,dash)
  if b.model then
    dash.model,dash.ffb=b.model,b.wheel
    dash.saved,dash.wheelSaved=b.model.n,b.wheel.n
  end
  b.dash,b.startSamples=dash,dash.model.n
  if b.seed then b.fingerprint=R.encode(dash.model)..';'..F.encode(dash.ffb) end
end
function P.recover(b,track,logger)
  local m=Practice.new(track.length,logger,track)
  local n=Memory.load(m,b.accepted)
  if not n or n==0 then return nil,'局部经验不足或路线已变' end
  if b.spec and b.spec.loadOnly then
    for _,c in pairs(m.cells) do c.learned,c.relief=nil,nil end
  end
  m.searching=false
  b.restored=n
  return {practice=m,ready=false}
end
function P.retreat(recalled,s,approaches)
  Practice.fail(recalled.practice,s,approaches)
end
local function five(b,start)
  local total=0
  for i=start,start+4 do
    if not b.clean[i] then return 0 end
    total=total+b.clean[i]
  end
  return math.floor(total+.5)
end
local function measure(b)
  local r=five(b,1)
  local id,ms=((b.results or b.bank).first or ''):match('^(%d+);(%d+)$')
  if not b.spec.loadOnly and not b.loadComparison and not b.comparison and id==b.seed and tonumber(ms)>0 and r>0 then b.vsB=(r-tonumber(ms))/5 end
  if not b.recallSeconds or b.recallSeconds<=0 then b.retention='未启用' b.vsB=nil return end
  if not b.gainSeconds and not b.pedalSeconds then b.retention='未观察到修正' return end
  if b.tail>0 and r>0 then
    b.vsA=(r-b.tail)/5
    b.retention=b.vsA<=2000 and '达标' or '未达标'
  else b.retention='可比圈不足' end
end
-- A paired queue compares its own two first-five sums, in either order.
-- Never borrow B1 from an earlier queue when this one runs R first.
local function compareFirst(b)
  local t,id=b.comparison,b.spec.id
  if not t or (id~='R' and id~='B1') or (t.seed and t.seed~=b.seed) then return end
  local ms=five(b,1)
  if ms<=0 or (id=='R' and (b.recallSeconds or 0)<=0) then return end
  t.seed,t[id]=b.seed,ms
  if t.R and t.B1 then b.vsB=(t.R-t.B1)/5 end
end
local function compareLoad(b)
  local t=b.loadComparison
  if not t or (b.recallSeconds or 0)<=0 or t.seed and t.seed~=b.seed then return end
  local ms=five(b,1)
  if ms<=0 then return end
  t.seed,t[b.spec.id]=b.seed,ms
  if t.R and t.L then b.vsLoad=(t.R-t.L)/5 end
end

local function cold(b)
  if b.changed or b.disabled or b.wear.failed or b.wear.active and b.wear.count==0
      or b.samples==0 then b.outcome='条件不符' return end
  local t=b.coldComparison
  if not t then return end
  local id=b.spec.candidate and 'N' or 'O'
  t[id]={first=five(b,1),last=five(b,b.budget-4),clean=b.clean}
  if not t.O or not t.N then return end
  if t.O.first>0 and t.N.first>0 then b.coldFirst=(t.N.first-t.O.first)/5 end
  if b.spec.short then return end
  if t.O.last>0 and t.N.last>0 then
    b.coldLast=(t.N.last-t.O.last)/5
    -- Same target for both: the old learner's mean of its last five clean attempts.
    b.target=t.O.last/5
    local function reached(group)
      for j=1,b.budget do
        if group.clean[j] and group.clean[j]<=b.target then return tostring(j) end
      end
      return '未达'
    end
    b.reached=reached(t.O)..' / '..reached(t.N)
  end
end

local function pair(b)
  local key=b.spec.reference and 'ref' or 'plan'
  local parts={b.seed}
  for i=6,10 do
    parts[#parts+1]=tostring(b.clean[i] or 0)
  end
  local results=b.results or b.bank
  results[key]=table.concat(parts,',')
  local function parse(raw)
    local a={}
    for x in raw:gmatch('%d+') do a[#a+1]=tonumber(x) end
    if #a==6 and a[1]==tonumber(b.seed) then return a end
  end
  local ref,plan=parse(results.ref),parse(results.plan)
  if not ref or not plan then b.pair='待另一组' return end
  local n,delta=0,0
  for j=2,6 do
    if ref[j]>0 and plan[j]>0 then n=n+1 delta=delta+plan[j]-ref[j] end
  end
  b.pairsClean=n
  b.pair=n>=3 and ('%+.3f s'):format(delta/n/1000) or '可比圈不足'
end
function P.finish(b)
  if b.result~='完成' then return end
  if b.spec.cold then cold(b) return end
  if not b.bank then return end
  if b.changed or b.disabled or b.wear.failed or b.wear.active and b.wear.count==0 then
    b.outcome='条件不符' return
  end
  if b.spec.paired then
    if b.dash.model.n~=b.startSamples or b.fingerprint~=R.encode(b.dash.model)..';'..F.encode(b.dash.ffb)
        or b.bank.seed~=b.original then
      b.outcome='模型已变化' return
    end
    if b.spec.recall then
      if not b.restored or b.bank.local075~=b.localOriginal then b.outcome='局部快照已变化' return end
      measure(b)
      compareLoad(b)
    else
      if b.spec.id=='B1' then
        local results=b.results or b.bank
        results.first=b.seed..';'..five(b,1)
      end
      pair(b)
    end
    compareFirst(b)
  elseif b.spec.id=='A' then
    if not b.dash or b.dash.model.n==0 or (b.cleanN or 0)<5 then b.outcome='样本不足' return end
    local s,w=R.encode(b.dash.model),F.encode(b.dash.ffb)
    if not R.decode(s) or not F.decode(w) then b.outcome='模型校验失败' return end
    local raw=b.id..';'..s..';'..w
    local profile,n=Memory.encode(b.practice)
    local localRecord=profile and n>0 and (b.id..';'..five(b,b.budget-4)..';'..profile) or ''
    b.bank.local075=localRecord
    if b.bank.local075~=localRecord then b.outcome='局部存档失败' return end
    b.bank.first,b.bank.ref,b.bank.plan='','',''
    b.savedCells=n or 0
    b.bank.seed=raw
    b.outcome=b.bank.seed==raw and ('已保存 #'..b.id) or '存档失败'
  end
end
return P
