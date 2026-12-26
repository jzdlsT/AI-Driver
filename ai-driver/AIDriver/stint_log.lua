-- Diagnostic only. A separate bounded archive for each activation, including
-- restarts in the same game session. Never consumed by a driving model.
local L={}
function L.open(storage,session,identity)
  local count=storage({serial=0},'driver051:archives:')
  local serial=count.serial+1
  local layout={head='',last='',events=0,frames=0,laps=0}
  for i=1,32 do layout['laps'..i]='' layout['events'..i]='' end
  for i=1,16 do layout['clip'..i]='' end
  local db=storage(layout,'driver051:archive'..(serial%8)..':')
  db.head=('AD51 %d session=%s %s'):format(serial,tostring(session),identity)
  db.events,db.laps,db.frames,db.last=0,0,0,''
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
  elseif msg:match('^score ') or msg:match('^guard ') or msg:match('^repeat ')
    or msg:match('^interrupt ') or msg:match('^cancel ') or msg:match('^shift timeout')
    or msg:match('^incident ') or msg:match('^recovery=') or msg:match('^return to pits') then
    add(t,'events',24,msg)
    if msg:match('^incident ') or msg:match('^shift timeout') or msg:match('^guard ') then
      t.trigger=msg
    end
  end
end
function L.flush(t,reason)
  local db=t.db
  if t.clip then
    db['clip'..(1+db.frames%16)]=table.concat(t.clip,'\n')
    db.frames=db.frames+1
    t.clip=nil
  end
  if reason then db.last=reason end
end
function L.sample(t,d,c,clutch)
  if t.at and d.time-t.at<.05 and not t.trigger then return end
  t.at=d.time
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
