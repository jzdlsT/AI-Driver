-- Experiment identity and matched tests, independent of CSP.
local R=require('./response')
local F=require('./steering_response')
local P={}
P.modes={
  {id='A',name='A · 参考线学习',laps=40,reference=true},
  {id='B1',name='B1 · 参考线复测',laps=10,reference=true,paired=true,fixed=true},
  {id='B2',name='B2 · 自主线复测',laps=10,paired=true,fixed=true},
  {id='C',name='C · 联合学习',laps=40},
  {id='C30',name='常规测试',laps=30},
  {id='A0',name='A0 · 不学习',laps=10,reference=true,fixed=true}
}
P.labels={}
for i,s in ipairs(P.modes) do P.labels[i]=s.name..'  ·  '..s.laps..' 圈' end
function P.select(i)
  return P.modes[i or 5] or P.modes[5]
end

-- A writes one complete record atomically. B never falls back to the
-- normal training store. Compare only against the exact same A run.
function P.open(b,mode,storage,profile,condition,wear,gain)
  b.spec,b.budget,b.wear=mode,mode.laps,wear
  b.condition=condition..' wear='..wear.label
  if mode.id~='A' and not mode.paired then return true end
  local k='exp073:'..profile..':'..b.condition..(':ffb%.5f:'):format(gain or 0)
  local ok,db=pcall(storage,{seed='',ref='',plan=''},k)
  if not ok or not db then return nil,'对照存档不可用' end
  b.bank=db
  if not mode.paired then return true end
  if type(db.seed)~='string' then return nil,'需同条件 A 组' end
  local id,s,w=db.seed:match('^(%d+);([^;]+);([^;]+)$')
  if not id then return nil,'需同条件 A 组' end
  local r,f=R.decode(s),F.decode(w)
  if not id or not r or not f or r.n==0 then return nil,'需同条件 A 组' end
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
    pair(b)
  elseif b.spec.id=='A' then
    if not b.dash or b.dash.model.n==0 or (b.cleanN or 0)<5 then b.outcome='样本不足' return end
    local s,w=R.encode(b.dash.model),F.encode(b.dash.ffb)
    if not R.decode(s) or not F.decode(w) then b.outcome='模型校验失败' return end
    local raw=b.id..';'..s..';'..w
    b.bank.seed=raw
    b.outcome=b.bank.seed==raw and ('已保存 #'..b.id) or '存档失败'
  end
end
return P
