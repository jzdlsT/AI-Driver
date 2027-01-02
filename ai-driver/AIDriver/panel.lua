-- CSP view only. No car access, learned state, pedal output or session commands.
local P={}
local min,max,abs,floor=math.min,math.max,math.abs,math.floor
local function clamp(x,a,b) return max(a,min(x,b)) end
local function ink(r,g,b,a) return rgbm(r/255,g/255,b/255,a or 1) end
local bg=ink(16,20,25,.985)
local card,track,edge=ink(31,38,47),ink(48,57,68),ink(51,58,67)
local light,dim=ink(243,247,252),ink(171,184,198)
local mint,navy=ink(195,249,81),ink(19,29,10)
local alert,red,blue=ink(255,196,102),ink(255,117,115),ink(127,189,255)
local font='Microsoft YaHei UI:@System'
local bold=font..';Weight=Bold'
local number='Bahnschrift:@System;Weight=Bold'
local function box(x,y,w,h,c,r)
  if w>0 and h>0 then ui.drawRectFilled(vec2(x,y),vec2(x+w,y+h),c,r or 0) end
end
local function text(x,y,w,h,s,px,c,align,face)
  if not s or w<=1 then return end
  s=tostring(s)
  ui.pushDWriteFont(face or font)
  local size=floor(px+.5)
  local extent=ui.measureDWriteText(s,size).x
  if extent>w then size=max(13,floor(size*w/extent)) end
  ui.dwriteDrawTextClipped(s,size,vec2(x,y),vec2(x+w,y+h),align or -1,0,false,c or light)
  ui.popDWriteFont()
end
local function hit(id,x,y,w,h)
  ui.setCursor(vec2(x,y))
  local click=ui.invisibleButton('##ad_'..id,vec2(w,h))
  return click,ui.itemHovered(),ui.itemActive()
end
local function button(id,x,y,w,h,s,px,color,fg)
  local pressed,hover,down=hit(id,x,y,w,h)
  box(x,y,w,h,color or card,6)
  if hover or down then box(x,y,w,h,down and ink(0,0,0,.18) or ink(255,255,255,.09),6) end
  text(x+4,y,w-8,h,s,px,fg,0,bold)
  return pressed
end
local function toggle(id,x,y,w,h,s,px,on)
  local pressed,hover=hit(id,x,y,w,h)
  if hover then box(x,y,w,h,card,5) end
  local k=h*.50
  text(x+2,y,w-2.2*k,h,s,px,light)
  box(x+w-2*k,y+h*.25,k*1.9,k,on and mint or track,k*.5)
  ui.drawCircleFilled(vec2(x+w-(on and .60 or 1.50)*k,y+h*.5),k*.36,on and navy or dim,24)
  return pressed
end
local function thin(x,y,w) box(x,y,w,1,edge) end
local function label(x,y,w,h,left,right,size,c)
  text(x,y,w*.51,h,left,size,dim)
  text(x+w*.51,y,w*.49,h,right,size,c or light,1,bold)
end

-- Width controls type size. Short windows lose secondary content to a
-- child scroll region rather than shrinking all glyphs or hiding takeover.
function P.layout(width,height,zoom)
  local wide=width>=604
  local col=wide and floor(width*.48) or width
  local scale=clamp(min(col/349,height/460+.12),.91,1.45)
  local f=clamp(floor(18*scale+.5)+zoom,16,27)
  local pad=clamp(floor(col*.043),10,23)
  local top=clamp(floor(height*.085),36,54)
  local action=max(39,min(floor(height*.11),floor(2.65*f)))
  local hero=clamp(floor(height*(wide and .26 or .17)),54,6*f)
  return {wide=wide,col=col,f=f,pad=pad,top=top,action=action,hero=hero}
end

local modes={{'key','按键切换'},{'seamless','无感交接'},{'training','AI 训练'}}
local Trace=require('./pedal_trace')
local function readouts(v,x,y,w,r,f)
  local function meter(i,name,value,color)
    local cw=(w-14)/3
    local left=x+i*(cw+7)
    text(left,y,cw,r,name..' '..value,f-1,color,0,bold)
  end
  meter(0,'油门',('%.0f%%'):format(v.gas*100),mint)
  meter(1,'刹车',('%.0f%%'):format(v.brake*100),red)
  meter(2,'方向',('%+.2f'):format(v.steer),blue)
end
local function pedals(v,x,y,w,h,f)
  -- Actual game inputs, shared 0..100% scale. Right edge is now.
  local title=math.min(1.45*f,h*.29)
  readouts(v,x,y,w,title,f)
  local top,bottom=y+title+4,y+h-4
  if bottom-top<14 then return end
  box(x,top-2,w,bottom-top+4,card,4)
  x,w=x+3,w-6
  for k=1,4 do box(x+w*k/5,top,1,bottom-top,track) end
  for k=0,2 do box(x,top+(bottom-top)*k/2,w,1,edge) end
  local pg,pb
  local function point(u,g,b)
    local px=x+w*u
    local gv,bv=vec2(px,bottom-(bottom-top)*g),vec2(px,bottom-(bottom-top)*b)
    if pg then
      ui.drawLine(pb,bv,red,2.3)
      ui.drawLine(pg,gv,mint,2.3)
    end
    pg,pb=gv,bv
  end
  Trace.each(v.history,point)
  point(1,clamp(v.gas,0,1),clamp(v.brake,0,1))
  ui.drawCircleFilled(pg,2.9,mint,12)
  ui.drawCircleFilled(pb,2.9,red,12)
end
local function timing(v,x,y,w,h,f)
  for i=0,1 do
    local left=x+i*(w+8)*.5
    local size=(w-8)*.5
    box(left,y,size,h,card,6)
    text(left+10,y+2,size-20,h*.4,i==0 and '上一圈' or '最快圈',f-2,dim)
    text(left+10,y+h*.36,size-18,h*.6,i==0 and v.last or v.best,
      f*1.40,i==1 and v.best~='--:--.---' and mint or light,-1,number)
  end
end
local function hero(v,x,y,w,h,f)
  box(x,y+3,w,h-6,card,7)
  local tall=h>=f*4
  local hn=tall and h*.69 or h
  local px=min(f*2.95,hn*.86)
  text(x,y,w*.40,hn,v.speed,px,light,1,number)
  text(x+w*.43,y+hn*.13,w*.22,hn*.82,'km/h',f,dim,-1,number)
  box(x+w*.685,y+hn*.17,1,hn*.66,edge)
  text(x+w*.71,y,w*.29,hn,v.gear==0 and 'N' or v.gear<0 and 'R' or v.gear,px*.87,mint,0,number)
  if tall then
    text(x+9,y+hn-3,w-18,h-hn,v.assists,f-2,dim,0)
  end
end
local function actions(v,out,x,y,w,h,f,testing)
  if v.between then
    if button('cancel_queue',x,y,w,h,'取消后续测试',f,red,navy) then out.cancel=true end
    return
  end
  if testing and not v.waiting and not v.active and not v.pending then
    if not v.canTest then
      text(x,y,w,h,'测试存档不可用',f,alert,0)
    elseif v.testBlock then
      box(x,y,w,h,card,6)
      text(x+4,y,w-8,h,v.testBlock=='请切驾驶视角' and '切到座舱或跟车视角' or '点击游戏窗口后再开始',f,alert,0,bold)
    elseif v.plan and v.plan.count==0 then
      box(x,y,w,h,card,6)
      text(x,y,w,h,'请勾选测试任务',f,dim,0,bold)
    else
      local start=v.plan and v.plan.standard and ('一键测试 · %d 圈'):format(v.plan.total)
        or v.plan and v.plan.count>1 and ('开始 %d 项 · %d 圈'):format(v.plan.count,v.plan.total)
        or '开始测试 · '..(v.budget or 30)..' 圈'
      if button('bench_start',x,y,w,h,start,f+1,mint,navy) then out.act='benchmark' end
    end
    return
  end
  if v.waiting or v.active then
    local left=floor((w-8)*.56)
    if v.waiting then
      if button('start',x,y,left,h,'交还 AI',f,mint,navy) then out.act='toggle' end
      if button('lock',x+left+8,y,w-left-8,h,'锁定手动',f,track) then out.act='lock' end
      return
    end
    if not v.finishing and not v.reset then
      local later=v.training and v.after and not v.stopAfter and not v.pit and not v.recovery
      if button('finish',x,y,left,h,later and '跑完本圈收车' or '收车回房',f,track) then
        out.act=later and 'toggle' or 'finish'
      end
    else
      text(x,y,left,h,v.reset and '正在救援' or '收车中',f,alert,0)
    end
    if button('manual',x+left+8,y,w-left-8,h,v.training and '紧急手动' or '手动接管',f,red,navy) then
      out.act=v.training and 'manual' or 'toggle'
    end
  else
    local name=v.pending and '取消启动' or v.inPit and '驶出维修区' or '开启 AI 驾驶'
    if button('start',x,y,w,h,name,f+1,v.pending and track or mint,v.pending and light or navy) then out.act='toggle' end
  end
end
local function input(v,out,x,y,w,h,f)
  text(x,y,w*.58,h,v.invalid and '请输入 0–999' or '目标圈数',f,v.invalid and red or light)
  if not v.invalid then text(x+w*.38,y,w*.30,h,'0 不限',f-2,dim,1) end
  local iw=floor(w*.27)
  ui.pushFont(ui.Font.Title)
  ui.pushStyleVar(ui.StyleVar.FramePadding,vec2(8,max(1,floor((h-6-ui.textLineHeight())*.5))))
  ui.pushStyleVar(ui.StyleVar.FrameRounding,5)
  ui.pushStyleColor(ui.StyleColor.FrameBg,track)
  ui.setCursor(vec2(x+w-iw,y+3))
  ui.setNextItemWidth(iw)
  out.goal=ui.inputText('##ad_goal',v.goalText)
  out.editing=ui.itemActive()
  ui.popStyleColor(1)
  ui.popStyleVar(2)
  ui.popFont()
end

local colors={purple=ink(210,154,255),green=ink(91,233,151),yellow=ink(255,208,93)}
local function diff(ms)
  if not ms then return '—' end
  if math.abs(ms)<.5 then ms=0 end
  return ('%+.3f'):format(ms/1000)
end
local function splits(a,x,y,w,f)
  local h=f*1.41
  local title=a.invalid and '本圈无效' or a.live and '实时差 · 对最快圈' or '上圈差 · 对最快圈'
  local delta=not a.invalid and a.delta
  label(x,y,w,h,title,diff(delta),f-1,delta and (delta<0 and colors.green or colors.yellow) or dim)
  y=y+h
  local cols=min(#a.rows,max(1,min(3,floor(w/92))))
  for i,v in ipairs(a.rows) do
    local j=(i-1)%cols
    local n=min(cols,#a.rows-i+1+j)
    local cw=(w-6*(n-1))/n
    local left=x+j*(cw+6)
    local color=colors[v.shade] or dim
    local ms=v.ms
    local clock=ms and ('%d:%02d.%03d'):format(floor(ms/60000),floor(ms/1000)%60,ms%1000) or '—'
    box(left,y,cw,2*h,card,5)
    box(left+4,y,cw-8,3,color,1)
    text(left+6,y+2,cw*.35,h,'S'..i,f-2,v.current and mint or dim,-1,bold)
    text(left+cw*.33,y+2,cw*.67-6,h,diff(v.delta),f-1,color,1,number)
    text(left+5,y+h,cw-10,h,clock,f,color,0,number)
    if v.current then box(left+cw*.3,y+2*h-3,cw*.4,3,mint,1) end
    if j==n-1 then y=y+h*2+5 end
  end
  return y
end

-- The pop-out has no driving controls. Drawing it must never make the main
-- window visible or change the manual takeover/close behaviour.
local function stamp(ms)
  if not ms then return '—' end
  return ('%d:%02d.%03d'):format(floor(ms/60000),floor(ms/1000)%60,floor(ms%1000))
end
local function wallBody(v,tab,x,y,w,f)
  local r=floor(2.22*f)
  local gap=floor(.52*f)
  local request=false
  local function row(k,value,c)
    label(x+2,y,w-4,r,k,value or '—',f-1,c)
    y=y+r
  end
  local function note(s,c)
    text(x,y,w,r*.87,s,f-2,c or dim)
    y=y+r*.87
  end
  local function pair(a,b,c,d,hue)
    local cw=(w-gap)/2
    for i=0,1 do
      local l=x+i*(cw+gap)
      box(l,y,cw,r*1.96,card,8)
      text(l+10,y+3,cw-20,r*.79,i==0 and a or c,f-2,dim)
      text(l+10,y+r*.77,cw-20,r,i==0 and b or d,f+5,i==0 and light or hue or mint,-1,bold)
    end
    y=y+r*1.96+gap
  end
  local function strip(name,value,c)
    box(x,y,w,r*1.72,card,8)
    box(x,y+8,3,r*1.72-16,c or mint,2)
    text(x+14,y+4,w-24,r*.67,name,f-3,dim)
    text(x+14,y+r*.6,w-24,r,value,f+2,c or light,-1,bold)
    y=y+r*1.72+gap
  end
  if tab==1 then
    strip(v.car..'   /   '..v.layout,v.status,v.attention and alert or mint)
    row('主赛道',v.track and '游戏路线可用' or '缺少路线',v.track and light or alert)
    row('维修区',v.pit,v.pit=='未对准出口' and alert or light)
    row('无感接管',v.axes or '停车检查')
    thin(x,y,w) y=y+gap
    row('当前胎损',v.wear)
    row('辅助状态',v.assists)
    row('模板差异',v.template,v.template and v.template~='一致' and alert or dim)
    if v.diffs then
      for _,delta in ipairs(v.diffs) do row(delta.key..' · 当前 / 模板',delta.value,alert) end
    end
    row('遥测归档',v.archive,v.archive=='归档失败' and red or light)
    note('仅提示设置差异，不修改游戏配置')
  elseif tab==2 then
    local t=v.times
    pair(v.previous and '上组最快' or '本组最快',stamp(t.best),'理论圈速',stamp(t.ideal),colors.purple)
    if t.best and t.ideal and t.best>=t.ideal then
      row('分段拼接差',('%.3f 秒'):format((t.best-t.ideal)/1000),blue)
    end
    note(t.custom and '赛事图参考段  /  同组有效圈' or '游戏赛段  /  同组有效圈')
    thin(x,y,w) y=y+gap
    local function sector(i,a,b,c,color)
      text(x,y,w*.15,r,i,f-2,dim)
      text(x+w*.15,y,w*.32,r,a,f-1,light,1,number)
      text(x+w*.48,y,w*.30,r,b,f-1,colors.purple,1,number)
      text(x+w*.79,y,w*.21,r,c,f-2,color or dim,1,number)
      y=y+r
    end
    sector('段','上圈','最佳','差值')
    for i,s in ipairs(t.rows) do
      sector('S'..i,stamp(s.last),stamp(s.pb),diff(s.loss),s.loss and (s.loss==0 and colors.purple or alert))
    end
    if not t.ideal then note('等待完整有效分段') end
    if t.ideal then note('理论圈速由各段最佳拼接，仅供复盘') end
    if v.progress then row('本组计时',v.progress) end
  elseif tab==3 then
    local a=v.fuel
    pair('当前油量',a.litres and ('%.1f L'):format(a.litres) or '—','预计续航',
      a.off and '不消耗' or a.laps and ('%.1f 圈'):format(a.laps) or '—')
    if not a.off then
      row('游戏估算油耗',a.per and ('%.2f L / 圈'):format(a.per) or '等待样本')
      if a.margin then
        row('本组余量估计',('%+.1f L'):format(a.margin),a.margin<0 and alert or mint)
        note('按剩余整圈估算，不含出场和回房')
      end
    end
    thin(x,y,w) y=y+gap
    note('胎芯温度  /  动态胎压')
    local cw=(w-gap)/2
    for i,title in ipairs({'左前','右前','左后','右后'}) do
      local t=v.corners[i]
      local l=x+(i-1)%2*(cw+gap)
      box(l,y,cw,r*2.23,card,7)
      text(l+9,y+3,cw-18,r*.68,title,f-2,dim)
      text(l+9,y+r*.64,cw-18,r*.79,t.temp and ('%.0f °C'):format(t.temp) or '—',f+3,light,-1,bold)
      text(l+9,y+r*1.4,cw-18,r*.72,t.psi and ('%.1f psi'):format(t.psi) or '—',f-1,blue)
      if i%2==0 then y=y+r*2.23+gap end
    end
  else
    local s=v.scan
    row('AI 驾驶',v.version)
    row('CSP',v.patch)
    row('主要接口',v.interfaces and '可用' or '部分缺失',v.interfaces and light or alert)
    local busy=s and s.worker
    if v.parked and not busy then
      request=button('scan',x,y,w,r*1.14,s and '重新检查' or '检查插件和全部赛道',f,card,mint)
      y=y+r*1.14+gap
    elseif busy then note(v.parked and '正在逐项检查…' or '已挂起 · 停车后继续',alert)
    else note('停止驾驶并停车后可检查',alert) end
    if s then
      if s.failed then note('扫描未完成 · 接口或文件不可用',alert) end
      row('文件匹配',('%d / %d'):format(s.checked-#s.changed-s.unknown,s.total))
      if s.unknown>0 then row('未验证',tostring(s.unknown),alert) end
      for _,file in ipairs(s.changed) do note('待核对  '..file,alert) end
      row('路线可解析',('%d / %d'):format(s.good,s.n))
      if s.finished and s.n==0 then note('未找到可读布局',alert) end
      note('文件可解析不代表实车通过')
      if #s.bad>0 then
        thin(x,y,w) y=y+gap
        note('待复核布局  /  主线 · 维修区')
        for _,bad in ipairs(s.bad) do row(bad.key,bad.main..' · '..bad.pit,alert) end
      end
    else
      note('按需运行，离开此页暂停扫描')
    end
  end
  ui.setCursor(vec2(x,y+4))
  ui.dummy(vec2(1,2))
  return request
end

function P.engineer(v,d,zoom)
  local width,height=ui.availableSpaceX(),ui.availableSpaceY()
  if width<170 or height<112 then return end
  local origin=ui.getCursor()
  local f=clamp(floor(width/21+.5)+(zoom or 0),16,24)
  local pad=clamp(floor(width*.045),9,22)
  local x,y,w=origin.x+pad,origin.y,width-pad*2
  box(origin.x,origin.y,width,height,bg,9)
  local h=clamp(height*.088,34,50)
  local active=d.tab or 1
  for i,s in ipairs({'检查','圈速','车辆','兼容'}) do
    local l=x+(i-1)*w/4
    if hit('engineering'..i,l,y,w/4,h) then d.tab=i end
    text(l,y,w/4,h,s,f,active==i and mint or dim,0,bold)
    box(l,y+h-2,w/4,active==i and 2 or 1,active==i and mint or edge)
  end
  local request
  ui.setCursor(vec2(origin.x,y+h+pad*.65))
  ui.childWindow('##pitwall'..active,vec2(width,height-h-pad*.65-2),false,ui.WindowFlags.ThinScrollbar,function()
    local a=ui.getCursor()
    request=wallBody(v,active,a.x+pad,a.y,ui.availableSpaceX()-2*pad,f)
  end)
  return request
end

local function drawer(v,out,p,x,y,w,avail,wide)
  local f=p.f
  local r=floor(f*2.18)
  local gap=floor(f*.42)
  local function section(title,right)
    text(x,y,w*.56,r*.84,title,f,light,-1,bold)
    text(x+w*.56,y,w*.44,r*.84,right,f-2,dim,1)
    y=y+r*.84
  end
  local function row(title,value,c)
    label(x,y,w,r,title,value,f-1,c)
    y=y+r
  end
  local function switch(key,title,value)
    if toggle(key,x,y,w,r,title,f,value) then out[key]=not value end
    y=y+r
  end
  local function pick(key,title,name)
    local click,hover=hit(key,x,y,w,r)
    if hover then box(x,y,w,r,card,5) end
    local part=key=='benchmark' and .60 or .39
    text(x+2,y,w*part,r,title,f,dim)
    text(x+w*part,y,w*(1-part)-24,r,name,f,light,1,bold)
    text(x+w-19,y,17,r,'›',f+7,mint,0,number)
    if click then out.page=key end
    y=y+r
  end
  -- Native combo text ignores the panel zoom. Use the same DWrite font,
  -- hit targets and scroll area as the rest of the dashboard.
  local function recent()
    local name=v.recent[v.recentIndex].label or '历史测试'
    if button('recent',x,y,w,r,name..'   ▾',f+1,card,mint) then out.menu=p.menu~='recent' and 'recent' or false end
    y=y+r+gap
    if p.menu=='recent' then
      for i,item in ipairs(v.recent) do
        if button('recent'..i,x,y,w,r,item.label or '历史测试',f+1,card,i==v.recentIndex and mint or light) then
          out.recentIndex,out.menu=i,false
        end
        y=y+r+3
      end
    end
  end
  local function tasks()
    local plan=v.plan
    if plan.count>1 then
      text(x,y,w,r,plan.order,f,mint,0,bold) y=y+r
      text(x,y,w,r,'前台启动 · 后台自动续测',f,alert,0,bold) y=y+r
    end
    if not plan.standard then
      if button('standard',x,y,w,r,'恢复一键方案',f,card,mint) then out.standard=true end
      y=y+r+5
    end
    local h=max(44,floor(f*2.46))
    local bw=(w-6)/2
    if v.shadowEnabled~=nil then switch('shadowEnabled','模型旁路 · 只预测',v.shadowEnabled) end
    if button('short077',x,y,w,r,'新旧短测  ·  5 + 5 圈',f,card,mint) then out.preset={11,12} end
    y=y+r+5
    if button('compare076',x,y,w,r,'0.7.7 对照  ·  100 圈',f,card,mint) then out.preset={8,7,9,10} end
    y=y+r+5
    if button('factors',x,y,bw,r,'记忆拆分 20',f,track,light) then out.preset={8,7} end
    if button('cold076',x+bw+6,y,bw,r,'新旧对照 80',f,track,light) then out.preset={9,10} end
    y=y+r+5
    if button('resume_short',x,y,bw,r,'补测 B1 + R',f,card,blue) then out.preset={2,7} end
    if button('resume_all',x+bw+6,y,bw,r,'全测跳过 A',f,card,blue) then out.preset={2,3,4,5,6,7} end
    y=y+r+5
    if button('preset1',x,y,bw,r,'走线全测',f,track,light) then out.preset={1,2,3} end
    if button('lines',x+bw+6,y,bw,r,'只测走线',f,track,light) then out.preset={2,3} end
    y=y+r+5
    local third=(w-12)/3
    if button('learn',x,y,third,r,'固定线',f,track,light) then out.preset={1} end
    if button('preset2',x+third+6,y,third,r,'原七项',f,track,light) then out.preset={1,2,3,4,5,6,7} end
    if button('preset3',x+2*third+12,y,third,r,'清空',f,track,light) then out.preset={} end
    y=y+r+gap
    for i,s in ipairs(v.modes) do
      local n=plan.rank[i]
      local click,hover=hit('task'..i,x,y,w,h)
      if click then out.task=i end
      box(x,y,w,h,hover and track or n and ink(42,56,39) or card,6)
      local k=min(f+7,30)
      local off=(h-k)*.5
      box(x+9,y+off,k,k,n and mint or edge,5)
      if n then text(x+9,y+off,k,k,n,f,navy,0,number)
      else box(x+11,y+off+2,k-4,k-4,card,4) end
      local fs=max(18,f+1)
      local right=min(w*.29,fs*3.2)
      text(x+k+18,y,w-k-right-18,h,s.name,fs,n and light or dim,-1,bold)
      text(x+w-right,y,right-9,h,s.laps..' 圈',fs,n and mint or light,1,bold)
      y=y+h+5
    end
    if plan.rank[2] or plan.rank[3] or plan.rank[7] or plan.rank[8] then
      text(x,y,w,r,plan.rank[1] and '复测使用本轮 A 快照' or '复测需已有同条件 A 快照',f,blue,0)
      y=y+r
    end
    y=y+gap
  end
  local function stopNow()
    if v.training and not v.finishing and not v.reset and not v.stopAfter and v.active and v.after and not v.pit and not v.recovery then
      if button('stop',x,y,w,r,'现在收车回房',f,card,alert) then out.act='finish' end
      y=y+r+gap
    end
  end
  if v.plan and v.plan.pos and p.page~='history' and (p.page~='main' or v.between) then
    section(('队列 %d / %d'):format(v.plan.pos,v.plan.count),v.between and '等待发车' or '运行中')
    text(x,y,w,r,v.spec,f+2,mint,-1,bold) y=y+r
    text(x,y,w,r,v.plan.order,f,light) y=y+r+gap
    if v.between then
      text(x,y,w,r,v.status,f,alert,0) y=y+r
    elseif v.plan.pos<v.plan.count then
      if button('cancel_rest',x,y,w,r,'只跑完当前任务',f,card,alert) then out.cancel=true end
      y=y+r+gap
    end
  end
  if v.between then
    row('自动切换','回房后续测')
  elseif p.page=='benchmark' or p.page=='history' then
    local history=p.page=='history'
    local b=history and v.previousTest or (not history and v.testing and v.benchmark or nil)
    if history then
      section('测试记录',b and ((v.recentIndex or 1)==1 and '上次 · ' or '历史 · ')..b.state or '无记录')
      if v.recent and #v.recent>0 then recent() end
    elseif v.testing then
      section('本次测试',b and b.state or '准备中')
    else
      section('测试准备',v.active and '请先收车' or v.testBlock or (v.plan and '可多选' or '待开始'))
    end
    if not history and not v.testing then
      if v.plan and not v.active and not v.pending and not v.waiting then
        tasks()
        if v.plan.count==0 then ui.setCursor(vec2(x,y)) ui.dummy(vec2(1,2)) return end
      end
      local h=r*1.8
      box(x,y,w,h,card,7)
      box(x,y+7,3,h-14,mint,1)
      text(x+12,y,w*.65-12,h*.54,v.carName or '当前车辆',f+1,light,-1,bold)
      text(x+12,y+h*.48,w*.65-12,h*.46,v.layoutName or '当前赛道',f-2,dim)
      text(x+w*.65,y,w*.35-10,h,(v.plan and v.plan.total or v.budget or 30)..' 圈',f+3,mint,1,bold)
      y=y+h+gap
      if v.spec then
        row('游戏胎损',v.wearLabel)
        if v.canLock or v.lockWear then switch('lockWear','仅本测试锁磨损里程',v.lockWear) end
        row('遥测归档',v.archiveLabel)
      end
      row('测试版本',v.testVersion or '—')
      if v.plan and v.plan.count>1 then
        row('起始状态','同场分组')
        row('完成后','收车回房')
        ui.setCursor(vec2(x,y)) ui.dummy(vec2(1,2))
        return
      end
      row('学习起点',v.loadOnly and '车辆＋局部负荷' or v.recall and '车辆＋局部记忆' or v.paired and '冻结 A 组快照' or '独立冷启动')
      row('计时检查点',v.budget==10 and '1 / 5 / 10' or '1 / 5 / 10 / '..(v.budget or 30))
      row('出场圈','不计入')
      row('无效圈','计入尝试')
      row('完成后','收车回房')
    elseif b then
      if not history and v.archiveLabel then row('遥测归档',v.archiveLabel) end
      local car,layout=b.title:match('^[^:]*:([^:]+):([^:]+)')
      if car then
        text(x,y,w,r*.78,car..'   /   '..layout,f-2,dim) y=y+r*.78
      end
      local done,total=b.rows:match('计时尝试|(%d+) / (%d+)')
      if done and tonumber(total)>0 then
        box(x,y+3,w,4,track,2)
        box(x,y+3,w*clamp(tonumber(done)/tonumber(total),0,1),4,history and blue or mint,2)
        y=y+gap+8
      end
      local function stat(title,value,c)
        local h=1.6*r
        box(x,y,w,h,card,6)
        text(x+10,y,w-20,h*.4,title,f-2,dim)
        text(x+10,y+h*.35,w-20,h*.6,value,f*1.55,c,-1,number)
        y=y+h+gap
      end
      stat(history and '历史最快' or '本次最快',b.rows:match('有效最快|([^\n]+)') or '—',history and blue or mint)
      local summary={'计时尝试','有效 / 无效','结束原因','最优连续五圈','R − B1 前五','前五 − B1 前五','R − L 前五','新 − 旧末五','预测样本 / 断点','版本'}
      local shown={['有效最快']=true}
      for _,key in ipairs(summary) do
        local value=b.rows:match(key..'|([^\n]+)')
        if value then
          row(key,value,key=='结束原因' and b.state~='完成' and alert or light)
          shown[key]=true
        end
      end
      if history and b.state~='完成' and not shown['结束原因'] then row('结束原因','未记录',alert) end
      y=y+gap
      local expanded=p.menu=='metrics'
      if button('metrics',x,y,w,r,expanded and '收起详细指标  −' or '展开详细指标  ＋',f-1,card,blue) then
        out.menu=not expanded and 'metrics' or false
      end
      y=y+r+gap
      if expanded then
        for key,value in b.rows:gmatch('([^|\n]+)|([^\n]+)') do
          if key=='旁路预测' or key=='保护 / 重复' or key=='走线可比 / 胜' or key=='同档上次' then
            thin(x,y,w) y=y+gap
          end
          if not shown[key] then row(key,value,value=='无效' and alert or light) end
        end
      end
    else
      text(x,y,w,r,history and '暂无历史测试' or '等待出场',f,dim)
      y=y+r
    end
  elseif p.page=='slot' then
    section('调校存档','独立保存')
    local cw=(w-gap*2)/3
    for i=1,9 do
      if button('slot_'..i,x+(i-1)%3*(cw+gap),y,cw,r,tostring(i),f+2,
          v.slot==i and mint or card,v.slot==i and navy or light) then
        out.slot=i out.page='main'
      end
      if i%3==0 then y=y+r+gap end
    end
    text(x,y,w,r,'更换车辆调校时可切换存档',f-2,dim) y=y+r
  elseif p.page=='more' then
    stopNow()
    pick('benchmark','版本测试指标',v.testing and '查看实时' or (v.budget or 30)..' 圈')
    section('驾驶选项',v.binding and '切换键  '..v.binding)
    if not v.active and not v.pending and v.mode=='key' then
      switch('rebind','修改切换键',v.rebind)
      if v.rebind then
        ui.setCursor(vec2(x,y+2))
        v.bind()
        y=y+r+8
      end
    end
    if v.archiveLabel then
      row('遥测归档',v.archiveLabel)
      if not v.active and not v.pending then
        if button('manualLog',x,y,w,r,v.manualLog and '停止手动录制' or '录制本人驾驶',f,card,mint) then out.manualLog=true end
        y=y+r+gap
      end
    end
    if v.observe~=nil and not v.active then switch('observe','下次驾驶记录标定',v.observe) end
    switch('rescue','卡死时允许重置一次',v.rescue)
    if v.training and v.active and not v.finishing and not v.stopAfter then
      switch('after','接管时跑完本圈',v.after)
    end
    thin(x,y,w)
    y=y+gap
    if v.splits then
      section(v.splits.custom and '赛事图参考段' or '游戏赛段','下划线 · 当前段')
      y=splits(v.splits,x,y,w,f)
      row('紫色','本次驾驶最快段')
      row('绿色 / 黄色','快于 / 未快于参考段')
      row('参考段','最快完整圈的同一段')
      row('当前段','实时计时与同位置差')
      row('未到达段','保留上圈成绩')
      row('差值单位','秒 · 负值领先')
    end
    if v.mode=='seamless' then
      section('无感交接','仅监测 · 无跟转力')
      row('游戏方向盘',v.wheelAngle and ('%+.1f°'):format(v.wheelAngle) or '—')
      local axis=v.wheel
      if axis then
        row('实体方向轴',('%+.1f%%'):format(100*axis.signed))
        row('油门 / 刹车轴',('%.1f%% / %.1f%%'):format(axis.gas*100,axis.brake*100))
      else
        local raw=v.rawAxes or {}
        local function show(x) return x and ('%.3f'):format(x) or '不可读' end
        row('方向原始值',show(raw.turn))
        row('油门原始值',show(raw.gas))
        row('刹车原始值',show(raw.brake))
      end
    end
    section('详细数据','踏板曲线 · 5 秒')
    text(x,y,w,r,v.status,f-1,v.active and mint or alert)
    y=y+r
    text(x,y,w,r,v.assists,f-1,light)
    y=y+r
    row('线路偏差',('%+.2f m'):format(v.error))
    row('滑移指标',('%.2f'):format(v.slip))
    if v.limit then row('当前控制',v.limit) end
    if v.policy=='self' then
      if v.grip then
        local t=v.grip
        row('抓地观察',v.gripLabel)
        row('低抓迹象 / 可比区',t.votes..' / '..t.matched)
        if t.suggest then row('换胎建议','多区持续下降') end
        row('低抓证据强度',('%.0f%%'):format(100*t.confidence))
        if t.stats then
          row('油门 / 制动往复',t.stats.flips..' / '..t.stats.brakes)
          row('制动误差',t.stats.err and ('%.2f m/s²'):format(t.stats.err) or '等待样本')
        end
      end
      if v.axles and v.axles.front then
        row('前 / 后轴余量估计',('%.2f / %.2f'):format(v.axles.front,v.axles.rear))
      end
      row('调校存档',tostring(v.slot))
      if v.samples then
        row('标定样本',tostring(v.samples)..(v.localStore and '  ·  本地' or '  ·  仅本段'))
        if v.bgFit then
          row('本段前台 / 后台',('%d / %d'):format(v.fgFit,v.bgFit))
          row('方向盘样本',tostring(v.wheelFit)..(v.wheelLocal and ' · 本地' or ' · 仅本段'))
          local cue=({clip='信号饱和',gain='增益已变',pending='积累中',soft='增幅减小',supported='有参照'})[v.wheelStatus]
          row('力反馈对比',cue or '暂无对比')
          if v.wheelEstimate then
            row('本圈最近对比',('%d km/h · %.2f×'):format(v.wheelEstimate.kmh,v.wheelEstimate.ratio))
          end
        end
        row('预测误差',v.samples>0 and ('%.2f m/s²'):format(v.mae) or '等待样本')
      end
    else
      row('基准圈',v.ref)
      row('规划倍率',v.pace)
    end
    if v.shadow then text(x,y,w,r,v.shadow,f-2,dim) y=y+r end
    thin(x,y,w)
    text(x,y,w,r,'暂停保留进度，关闭面板退出驾驶',f-2,alert)
    y=y+r
    text(x,y,w,r,v.policy=='self' and '工程版 · 后台座舱可标定' or '对照策略 · 后台继续驾驶',f-2,dim)
    y=y+r
  elseif not v.active and not v.pending then
    section('接管方式',v.mode=='key' and '切换键  '..v.binding or '离线单车')
    local bw=(w-8)/3
    for i,pair in ipairs(modes) do
      local on=v.mode==pair[1]
      if button('mode_'..pair[1],x+(i-1)*(bw+4),y,bw,r,pair[2],f-1,
        on and ink(47,61,36) or card,on and mint or dim) then out.mode=pair[1] end
    end
    y=y+r+gap
    pick('slot','调校存档',('%02d'):format(v.slot))
    thin(x,y,w) y=y+gap
    if v.training then
      input(v,out,x,y,w,r+4,f)
      y=y+r+4
      switch('freeze','冻结学习',v.freeze)
      switch('after','接管时跑完本圈',v.after)
    elseif not wide then
      y=y+gap
      timing(v,x,y,w,3.7*f,f) y=y+3.7*f+gap
      pedals(v,x,y,w,5.55*f,f) y=y+5.7*f
    end
  else
    local title='有效圈  '..tostring(v.valid)
    local caption=v.learning
    if v.training then
      local done=v.finishing or v.goal>0 and v.attempts>=v.goal
      local total=v.goal>0 and (' / '..v.goal) or ''
      title=v.pending and '等待启动' or done and ('已完成 '..v.attempts..' 圈')
        or not v.timed and '出场圈' or ('第 '..(v.attempts+1)..total..' 圈')
      caption='有效 '..v.valid..' · '..caption
    end
    if v.plan and v.plan.pos and v.training then title=('%d/%d  ·  '):format(v.plan.pos,v.plan.count)..title end
    local advisory=v.grip and v.grip.suggest and not v.finishing
    if advisory then caption='低抓 · 建议换胎' end
    label(x,y,w,1.6*f,title,caption,f-1,(v.frozen or advisory) and alert or mint)
    y=y+1.6*f
    if v.training and v.goal>0 then
      box(x,y,w,3,track,2)
      box(x,y,w*clamp(v.attempts/v.goal,0,1),3,mint,2)
      y=y+7
    end
    local th=3*f
    timing(v,x,y,w,th,f)
    y=y+th+3
    if v.splits then y=splits(v.splits,x,y,w,f) end
    if not wide then
      local ph=clamp(avail-y-5,4.3*f,8*f)
      pedals(v,x,y,w,ph,f)
      y=y+ph
    end
    if wide then
      if v.samples then
        thin(x,y,w)
        row('标定样本',tostring(v.samples)..(v.localStore and '  ·  本地' or '  ·  仅本段'))
      elseif v.policy~='self' then row('基准圈',v.ref) end
      stopNow()
      if not v.pending then
        label(x,y,w,r,'驾驶方式',v.mode=='key' and '切换键  '..v.binding or v.training and 'AI 训练' or '无感交接',f-2)
        y=y+r
      end
    end
  end
  ui.setCursor(vec2(x,y))
  ui.dummy(vec2(1,2))
end

function P.draw(v,prefs)
  local out={}
  local origin=ui.getCursor()
  local width,height=ui.availableSpaceX(),ui.availableSpaceY()
  if width<180 or height<120 then return out end
  local zoom=prefs.zoom or 0
  local p=P.layout(width,height,zoom)
  if prefs.running~=v.active or prefs.pending~=v.pending then prefs.page=v.testing and 'benchmark' or 'main' end
  if prefs.testing and not v.testing and not v.active and v.previousTest and v.previousTest.state=='完成' then prefs.page='history' end
  if v.between then prefs.page='benchmark' end
  prefs.running,prefs.pending,prefs.testing=v.active,v.pending,v.testing
  p.page=prefs.page or 'main'
  p.menu=prefs.menu
  local x,y=origin.x+p.pad,origin.y
  local f,w=p.f,p.col-2*p.pad
  box(origin.x,origin.y,width,height,bg,8)
  local h=p.top
  local key=min(w*.15,52)
  local menu=min(w*.24,78)
  local cut=x+w-menu-2*key-8
  local hue=v.active and ink(86,230,162) or alert
  for i=0,2 do
    ui.drawLine(vec2(x+2+i*6,y+h*.5+6),vec2(x+7+i*6,y+h*.5-6),i==2 and light or mint,3)
  end
  text(x+27,y,cut-x-31,h,v.status,f,hue,-1,bold)
  local down=button('smaller',cut,y+4,key-2,h-8,'A−',f-1,card,dim)
  local up=button('larger',cut+key,y+4,key-2,h-8,'A+',f-1,card,light)
  if down or up then out.zoom=clamp(zoom+(up and 2 or -2),-6,8) end
  if button('more',x+w-menu,y+4,menu,h-8,p.page=='main' and '更多' or '返回',f-1,card,mint) then
    out.page=p.page=='main' and 'more' or 'main'
  end
  y=y+h+2
  local nav=height>=160 and clamp(floor(height*.073),26,44) or 0
  local keys={'main','benchmark','history','engineer'}
  if nav>0 then
    for i,title in ipairs({'驾驶','测试','历史','工程'}) do
      local l=x+(i-1)*w/4
      local on=p.page==keys[i]
      if hit('tab_'..keys[i],l,y,w/4,nav) then
        if i==4 then out.engineer=true else out.page=keys[i] end
      end
      text(l,y-1,w/4,nav,title,f-1,on and mint or dim,0,bold)
      box(l,y+nav-2,w/4,on and 2 or 1,on and mint or edge)
    end
  end
  y=y+nav+3
  local ready=not v.active and not v.pending and not v.waiting
  if p.wide or not ready or (p.page~='benchmark' and p.page~='history') then
    local hh=max(0,min(p.hero,origin.y+height-y-p.action-56))
    if hh>=40 then hero(v,x,y,w,hh,f) y=y+hh+4 end
  end
  if p.page=='history' and ready then
    if button('to_test',x,y,w,p.action,'返回测试设置',f,card,light) then out.page='benchmark' end
  else
    actions(v,out,x,y,w,p.action,f,p.page=='benchmark')
  end
  y=y+p.action+p.pad*.63
  local sx,sy,sw=origin.x,y,width
  if p.wide then
    box(origin.x+p.col,origin.y+10,1,height-20,edge)
    sx,sy,sw=origin.x+p.col+1,origin.y+5,width-p.col-1
    local remaining=max(0,origin.y+height-y-8)
    local r=min(remaining/3,2.1*f)
    if r<f*1.23 then
      readouts(v,x,y,w,remaining,f)
    else
      pedals(v,x,y,w,r*3,f) y=y+r*3+6
      if origin.y+height-y>=f*3.9 then
        if not v.active and not v.pending then timing(v,x,y,w,3.65*f,f)
        else
          thin(x,y,w)
          label(x,y,w,2*f,'线路偏差',('%+.2f m'):format(v.error),f-1)
          label(x,y+2*f,w,1.9*f,'滑移指标',('%.2f'):format(v.slip),f-1)
        end
      end
    end
  else
    thin(x,y,w)
    sy=sy+4
  end
  local sh=height-(sy-origin.y)-3
  if sh>20 then
    ui.setCursor(vec2(sx,sy))
    local id='##ad_'..p.page..(v.active and '_run' or '_ready')
    ui.childWindow(id,vec2(sw,sh),false,ui.WindowFlags.ThinScrollbar,function()
      local a=ui.getCursor()
      local avail=ui.availableSpaceX()-2*p.pad
      drawer(v,out,p,a.x+p.pad,a.y,avail,sh,p.wide)
    end)
  end
  if out.menu~=nil then prefs.menu=out.menu end
  if out.page or out.act then prefs.menu=nil end
  prefs.page=out.page or p.page
  return out
end
return P
