-- Diagnostic only. A separate bounded archive for each activation, including
-- restarts in the same game session. Never consumed by a driving model.
local L={}
function L.open(storage,session,identity)
  local count=storage({serial=0},'driver051:archives:')
  local serial=count.serial+1
  local layout={head='',last='',events=0,frames=0,laps=0,blocks=0}
  for i=1,32 do layout['laps'..i]='' layout['events'..i]='' end
  for i=1,16 do layout['clip'..i]='' layout['control'..i]='' end
  local db=storage(layout,'driver051:archive'..(serial%8)..':')
  db.head=('AD51 %d session=%s %s'):format(serial,tostring(session),identity)
  db.events,db.laps,db.frames,db.last=0,0,0,''
  db.blocks=0
  count.serial=serial
  return {db=db,id=serial,pre={}}
end
local function add(t,kind,width,msg)
  local db=t.db
  local n=db[kind]
  local tag=kind..(1+math.floor(n/width)%32)
  db[tag]=(n%width==0 and '' or db[tag])..('%d.%d %s\n'):format(t.id,n,msg)
  db[kind]=n+1
end
function L.note(t,msg)
  if msg:match('^CROSS ') then
    add(t,'laps',16,msg:match('^(.-) samples=') or msg:sub(1,170))
    local a=t.strongest
    if a then
      add(t,'events',24,('pressure lap=%s at=%.5f peak=%.3f rise=%.3f release=%.3f overlap=%.3f'):format(
        msg:match('count=(%d+)') or '?',a.at,a.peak,a.top-a.start,a.last-a.top,a.overlap))
    end
    t.press,t.strongest=nil,nil
  elseif msg:match('^lift ') or msg:match('^line ') or msg:match('^verdict ') or msg:match('^practice ') or msg:match('^release ') or msg:match('^axle ') or msg:match('^replica ') or msg:match('^update ')
    or msg:match('^effect ') or msg:match('^response ') or msg:match('^explore ') or msg:match('^score ') or msg:match('^guard ') or msg:match('^repeat ')
    or msg:match('^pause ') or msg:match('^health ') or msg:match('^discovery ')
    or msg:match('^interrupt ') or msg:match('^cancel ') or msg:match('^shift timeout')
    or msg:match('^incident ') or msg:match('^recovery=') or msg:match('^return to pits') then
    add(t,'events',24,msg)
    if msg:match('^incident ') or msg:match('^shift timeout') or msg:match('^guard ') then
      t.trigger=msg
    end
  end
end
local function saveBlock(t)
  if not t.block then return end
  local db=t.db
  db['control'..(1+db.blocks%16)]=table.concat(t.block,'\n')
  db.blocks=db.blocks+1
  t.block=nil
end

-- Separate from AD51 incident clips. The ordinal and activation ID
-- distinguish old slots after a restart. Never use these rows for learning.
local function control(t,d,c)
  if d.finishing or d.recovery or d.pit then return end
  if not d.gasTest and not d.pedal063 and not d.merging and not d.parallel and c.v<35 then return end
  if t.lastControl and d.time-t.lastControl<.09 then return end
  t.lastControl=d.time
  local cause=d.locked and 'lock' or c.assisted and 'assist'
    or math.abs(d.beta or 0)>.03 and d.brake>0 and 'rotation'
    or d.urgent and 'deficit' or d.filter~='none' and d.filter or d.limit or '-'
  t.block=t.block or {('AD52 %d block=%d'):format(t.id,t.db.blocks)}
  t.block[#t.block+1]=('B %.2f %.5f %.2f %.2f %.4f %.4f %.2f %.2f %.2f %.2f %.2f %.2f %.3f %.3f %.3f %.3f %.3f %.3f %s %s'):format(
    d.time,c.s,c.v,d.look or 0,d.yawTrim or 0,d.steer,d.reserve or 0,d.need052 or 0,d.measured or -99,
    d.available052 or 0,d.force052 or 0,d.previewScale or 1,d.rawBrake or 0,d.brake,c.actualBrake or -1,
    d.rawGas or 0,d.gas,c.actualGas or -1,cause,d.gasTest or d.pedal063 or '-')..(' %.3f %.3f %.2f %.2f'):format(
      d.refGas063 or 0,d.refBrake063 or 0,d.entryDecel or 0,d.responseError or 0)
    ..(' %s %.2f %.2f %.3f %.3f %.3f %s %s'):format(
      d.merging and 'merge' or d.parallel and 'parallel' or 'follow',d.preview or 0,d.envelope or 0,
      d.constraintGain or 1,d.constraintTrial or 1,d.lineOffset or 0,d.pedalBlock or '-',
      not d.practice and 'off' or d.readOnly and 'accepted' or 'open')
  if #t.block>=33 then saveBlock(t) end
end
function L.flush(t,reason)
  saveBlock(t)
  local db=t.db
  if t.clip then
    db['clip'..(1+db.frames%16)]=table.concat(t.clip,'\n')
    db.frames=db.frames+1
    t.clip=nil
  end
  if reason then db.last=reason end
end
-- Archive the strongest observed application per lap. Steering overlap
-- is a proxy only; it cannot establish the driver's intended technique.
function L.pressure(t,d,c)
  local b=c.actualBrake
  if not b or not d.lap or d.finishing or d.pit or d.recovery or d.gap
      or c.override or d.discontinuity then t.press=nil return end
  local a=t.press
  if a and (d.time<=a.last or d.time-a.last>.18) then a=nil t.press=nil end
  if not a and b>.05 then
    a={start=d.time,at=c.s,last=d.time,peak=b,top=d.time,overlap=0}
    t.press=a
  end
  if not a then return end
  if b>a.peak then a.top,a.peak,a.overlap=d.time,b,0
  elseif b>.01 and b<a.peak and math.abs(d.steer)>.035 then
    a.overlap=a.overlap+d.time-a.last
  end
  a.last=d.time
  if b<.01 then
    if not t.strongest or a.peak>t.strongest.peak then t.strongest=a end
    t.press=nil
  end
end
function L.sample(t,d,c,clutch)
  if t.at and d.time-t.at<.05 and not t.trigger then return end
  t.at=d.time
  L.pressure(t,d,c)
  control(t,d,c)
  local row=('Q %.3f %.5f %.2f %d %.0f %.2f %.3f %.3f %.3f %.2f %.2f %.2f %s'):format(
    d.time,c.s,c.v,c.gear,c.rpm or 0,clutch or 1,d.gas,d.brake,d.steer,
    d.error or 0,d.beta or 0,d.slip or 0,d.limit or '-')
  if t.trigger then
    if not t.clip then
      t.clip={('AD51 %d %s'):format(t.id,t.trigger),table.concat(t.pre,'\n')}
      t.untilTime=d.time+4
    else t.clip[#t.clip+1]=t.trigger end
    t.trigger=nil
  end
  if t.clip then
    t.clip[#t.clip+1]=row
    if d.time>=t.untilTime or #t.clip>=150 then L.flush(t) end
  end
  t.pre[#t.pre+1]=row
  if #t.pre>36 then table.remove(t.pre,1) end
end
return L
