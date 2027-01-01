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
  {id='R',name='R · 局部记忆复测',laps=10,reference=true,paired=true,fixed=true,recall=true}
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
  local ok,db=pcall(storage,{seed='',ref='',plan='',first='',local075=''},k)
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
  local id,ms=(b.bank.first or ''):match('^(%d+);(%d+)$')
  if not b.comparison and id==b.seed and tonumber(ms)>0 and r>0 then b.vsB=(r-tonumber(ms))/5 end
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
local function pair(b)
  local key=b.spec.reference and 'ref' or 'plan'
  local parts={b.seed}
  for i=6,10 do
    parts[#parts+1]=tostring(b.clean[i] or 0)
  end
  b.bank[key]=table.concat(parts,',')
  local function parse(raw)
    local a={}
    for x in raw:gmatch('%d+') do a[#a+1]=tonumber(x) end
    if #a==6 and a[1]==tonumber(b.seed) then return a end
  end
  local ref,plan=parse(b.bank.ref),parse(b.bank.plan)
  if not ref or not plan then b.pair='待另一组' return end
  local n,delta=0,0
  for j=2,6 do
    if ref[j]>0 and plan[j]>0 then n=n+1 delta=delta+plan[j]-ref[j] end
  end
  b.pairsClean=n
  b.pair=n>=3 and ('%+.3f s'):format(delta/n/1000) or '可比圈不足'
end
function P.finish(b)
  if not b.bank or b.result~='完成' then return end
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
    else
      if b.spec.id=='B1' then b.bank.first=b.seed..';'..five(b,1) end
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
    b.bank.first=''
    b.savedCells=n or 0
    b.bank.seed=raw
    b.outcome=b.bank.seed==raw and ('已保存 #'..b.id) or '存档失败'
  end
end
return P
