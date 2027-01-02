-- Frozen 10 Hz instrument-only observers. No write path to the controller.
local R=require('./response')
local W=require('./shadow_weights')
local D=require('./residual')
local S={}
local abs,exp,floor=math.abs,math.exp,math.floor
local function tanh(x) return 2/(1+exp(-2*x))-1 end
local function dot(w,x)
  local v=w[#w]
  for i=1,#w-1 do v=v+x[i]*w[i] end
  return v
end
local function group()
  return {n=0,sum={0,0,0,0,0,0,0},hist={{},{},{},{},{},{},{}},live=0,paired=0}
end
function S.new()
  return {residual=D.new(),reg=assert(R.decode(W.regression)),hist={},due={},all=group(),power=group(),
    brake=group(),turn=group(),calls=0,total=0,peak=0,cuts=0,h={},u={},z={},r={}}
end
function S.predict(s,x)
  local h,u,z,r=s.h,s.u,s.z,s.r
  for i=1,12 do h[i]=tanh(dot(W.hidden[i],x)) end
  local mlp=dot(W.out[1],h)
  for j=1,8 do h[j]=0 end
  for k=0,5 do
    for i=1,5 do u[i]=x[k*5+i] end
    for i=1,8 do u[5+i]=h[i] end
    for i=1,8 do
      z[i]=1/(1+exp(-dot(W.z[i],u)))
      r[i]=1/(1+exp(-dot(W.r[i],u)))
    end
    for i=1,8 do u[5+i]=r[i]*h[i] end
    for i=1,8 do h[i]=h[i]+z[i]*(tanh(dot(W.candidate[i],u))-h[i]) end
  end
  local v,g,b=x[26]*40,x[27],x[28]
  local a,brake,coast=R.predict(s.reg,v*3.6,1,x[29],5,9)
  local prior=5*g-9*b-.25-.00065*v*v
  local reg=g*(a-.18-.00038*v*v)-(1-g)*coast-b*brake
  return {reg-prior,dot(W.linear[1],x),mlp,dot(W.head[1],h)},prior
end
local function add(t,p,y)
  t.n=t.n+1
  if p[5] then t.live=t.live+1 end
  if p[7] then t.paired=t.paired+1 end
  for i=1,#p do
    local err=abs(p[i]-y)
    t.sum[i]=t.sum[i]+err
    local bin=math.min(1000,floor(err*20))
    local h=t.hist[i]
    h[bin]=(h[bin] or 0)+1
  end
end
function S.cut(s)
  if s and s.last then
    s.last,s.next,s.v,s.hist,s.due=nil,nil,nil,{},{}
    D.cut(s.residual)
    s.cuts=s.cuts+1
  end
end
-- At each grid point use only the last indication and command available
-- by that time. Never interpolate inputs with the next frame.
local function sample(s,t,data)
  local v,g,b,turn=data[1]/3.6,data[2],data[3],data[4]
  local old=s.v
  s.v=v
  if not old then return end
  local a=s.hist
  if #a==30 then
    for i=1,25 do a[i]=a[i+5] end
    for i=26,30 do a[i]=nil end
  end
  local n=#a
  a[n+1],a[n+2],a[n+3],a[n+4],a[n+5]=v/40,g,b,turn,(v-old)*2
  if #a<30 then return end
  local p,prior=S.predict(s,a)
  for i=1,4 do
    p[i]=p[i]+prior
    assert(abs(p[i])<math.huge)
  end
  -- Separate deployed comparator. It has its own gear history and may
  -- adapt during A. Only the two diagnostic residual heads can see it.
  if data[5] then p[5]=data[5] end
  -- Both residual heads use the same frozen forecasts and the deployed
  -- comparator. Predictions are enqueued before a delayed label arrives.
  local ticket
  if not s.disabled then
    local ok,result=pcall(D.predict,s.residual,t,p)
    if ok then ticket=result else s.disabled=true end
    if ticket then p[6],p[7]=ticket.linear,ticket.net end
  end
  local due=s.due
  due[#due+1]={ticket=ticket,v=v,p=p,t=t,power=g>=.45,brake=b>=.2,turn=turn>=.05}
  if #due<3 then return end
  local d=table.remove(due,1)
  local actual=(v-d.v)*5
  add(s.all,d.p,actual)
  if d.power then add(s.power,d.p,actual) end
  if d.brake then add(s.brake,d.p,actual) end
  if d.turn then add(s.turn,d.p,actual) end
  if d.ticket and not s.disabled then
    local ok,learned=pcall(D.learn,s.residual,d.ticket,t,actual)
    if not ok then s.disabled=true end
    if not learned then D.cut(s.residual) end
  end
  return d,actual
end
function S.tick(s,t,kmh,g,b,steer,live)
  if not (t and t>=0 and t<math.huge and kmh and kmh>=10 and kmh<=600
      and g and g>=0 and g<=1 and b and b>=0 and b<=1 and steer and abs(steer)<=1) then
    S.cut(s) return
  end
  if s.last and (t<s.last or t-s.last>100.001) then S.cut(s) end
  if t==s.last then return end
  local point=s.point or {}
  local d,y
  if s.next and t>s.next then
    d,y=sample(s,s.next,point)
    s.next=s.next+100
  end
  point[1],point[2],point[3],point[4]=floor(kmh+.5),g,b,abs(steer)
  point[5]=live
  s.point,s.last=point,t
  if not s.next or t==s.next then
    d,y=sample(s,t,point)
    s.next=t+100
  end
  return d,y
end
local function observe(s,t,kmh,g,b,steer,log,model,gear,drive,braking)
  local clock=os and os.preciseClock
  local start=clock and clock()
  local live
  if model and gear and gear>=1 and drive and braking and kmh and g and b and steer then
    local k=floor(kmh+.5)
    local a,stop,coast=R.predict(model,k,gear,steer,drive,braking)
    live=g*(a-.18-.00038*(k/3.6)^2)-(1-g)*coast-b*stop
    if not (abs(live)<math.huge) then live=nil end
  end
  local d,y=S.tick(s,t,kmh,g,b,steer,live)
  if d and log then
    log(('AD076 ms=%.2f y=%.4f reg=%.4f rls=%.4f mlp=%.4f gru=%.4f live=%s linear=%s net=%s'):format(d.t,y,d.p[1],d.p[2],d.p[3],d.p[4],d.p[5] and ('%.4f'):format(d.p[5]) or '-',
      d.p[6] and ('%.4f'):format(d.p[6]) or '-',d.p[7] and ('%.4f'):format(d.p[7]) or '-'))
  end
  if start then
    local us=math.max(0,(clock()-start)*1e6)
    s.total,s.calls,s.peak=s.total+us,s.calls+1,math.max(s.peak,us)
    -- Isolated GC spikes are not sustained pressure. Drop only the
    -- diagnostic path after three consecutive over-budget callbacks.
    s.slow=us>1000 and (s.slow or 0)+1 or 0
    if s.slow>=3 then s.failed,s.timeout=true,true end
  end
end
function S.frame(s,...)
  if s and not s.failed and not pcall(observe,s,...) then s.failed=true end
end
local function percentile(t,i)
  local n=0
  for j=0,1000 do
    n=n+(t.hist[i][j] or 0)
    if n>=.95*(i>5 and t.paired or i==5 and t.live or t.n) then return j==1000 and '≥50' or ('%.2f'):format((j+1)/20) end
  end
end
function S.report(s,add)
  if not s or s.failed then
    add('旁路预测',s and s.timeout and '超时 · 已停用' or '异常 · 已停用')
    return
  end
  add('旁路预测','仅评估 · 不控车')
  add('场内残差',s.disabled and '异常 · 停用' or ('已更新 '..s.residual.n))
  add('预测样本 / 断点',s.all.n..' / '..s.cuts)
  if s.calls>0 then add('帧均 / 峰值 μs',('%.1f / %.1f'):format(s.total/s.calls,s.peak)) end
  for k,t in ipairs({s.all,s.power,s.brake,s.turn}) do
    local name=({'全部','加速','制动','转弯'})[k]
    add(name..'样本',t.n)
    if t.live>0 then
      add(name..' 实车回归 N',t.live)
      add(name..' 实车均误 / P95',('%.3f / %s'):format(t.sum[5]/t.live,percentile(t,5)))
    end
    if t.paired>0 then
      add(name..' 残差配对数',t.paired)
      if t.live~=t.paired then add(name..' 残差对照','样本不齐 · 不验收') end
      for i=6,7 do
        add(name..(i==6 and ' 线性残差' or ' 神经残差')..' 均误 / P95',
          ('%.3f / %s'):format(t.sum[i]/t.paired,percentile(t,i)))
      end
    end
    if t.n>0 then
      for i,id in ipairs({'局部','RLS','MLP','GRU'}) do
        add(name..' '..id..' 均误 / P95',('%.3f / %s'):format(t.sum[i]/t.n,percentile(t,i)))
      end
    end
  end
end
return S
