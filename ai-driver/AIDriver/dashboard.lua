-- Engineering adapter. Both views read the same rounded instrument stream.
-- No screen recognition, no hidden physics labels and no callbacks from UI.
local R=require('./response')
local F=require('./steering_response')
local B={}
function B.profile(car,track,compound,wet,auto,tc,abs,slot)
  if not compound or compound=='' or wet==nil then return end
  return table.concat({'lab051',car,track,compound,wet and 'wet' or 'dry',
    auto and 'at' or 'mt',tc or -1,abs or -1,slot,''},':')
end

local function get(storage,key,codec,legacy)
  if not key or not storage then return end
  local ok,db=pcall(storage,{model=''},key)
  if not ok or not db then return end
  local raw=db.model
  if raw=='' and legacy then
    local found,old=pcall(storage,{model=''},legacy)
    if found and old then raw=old.model end
  end
  if raw=='' then return db end
  local m=codec.decode(raw)
  if m then return db,m end
  -- Never replace a damaged checkpoint.
end
function B.open(key,storage,gain)
  local legacy=key and key:match('^lab045:') and key:gsub('^lab045:','lab043:')
  if key and key:match('^lab050:') then legacy=key:gsub('^lab050:','lab045:') end
  if key and key:match('^lab051:') then legacy=key:gsub('^lab051:','lab050:') end
  local store,m=get(storage,key,R,legacy)
  if store and not m and key:match('^lab051:') then
    local older=key:gsub('^lab051:','lab045:')
    local _,prior=get(storage,older,R)
    m=prior
  end
  local wheel,ffb
  if key and type(gain)=='number' and gain>0 and gain<100 then
    local suffix=('wheel:%.5f:'):format(gain)
    wheel,ffb=get(storage,key..suffix,F,legacy and legacy..suffix)
  end
  m=m or R.new()
  ffb=ffb or F.new()
  return {model=m,key=key,store=store,saved=m.n,ffb=ffb,wheel=wheel,wheelSaved=ffb.n,
    gain=gain,fg=0,bg=0,reason='idle',perGear={}}
end
-- Snapshot only fitted cells. No unfinished pedal windows cross the boundary.
local function snapshot(m)
  local r={cells={}}
  for k,v in pairs(m) do if type(v)=='number' then r[k]=v end end
  for k,v in pairs(m.cells) do
    local cell={}
    for name,x in pairs(v) do cell[name]=x end
    r.cells[k]=cell
  end
  return r
end
function B.checkpoint(b)
  b.prior,b.wheelPrior=snapshot(b.model),snapshot(b.ffb)
end
function B.undo(b)
  if not b.prior then return end
  b.model,b.ffb=b.prior,b.wheelPrior
  b.last,b.gear,b.ffb.status=nil,nil,'idle'
  B.checkpoint(b)
end

local function write(db,model,codec)
  local raw=codec.encode(model)
  if not codec.decode(raw) then return false end
  return pcall(function() db.model=raw end)
end
function B.save(b)
  if b.wheel and b.wheelSaved~=b.ffb.n and write(b.wheel,b.ffb,F) then b.wheelSaved=b.ffb.n end
  if not b.store or b.saved==b.model.n then return false end
  if not write(b.store,b.model,R) then return false end
  b.saved=b.model.n
  return true
end

function B.draw(draw,speed,gear)
  local digits,shift=string.format('%.0f',speed),string.format('%d',gear)
  draw(digits..' km/h    S 自主标定    Gear '..shift,digits,shift)
end
function B.interrupt(b,reason)
  R.cut(b.model)
  F.cut(b.ffb)
  b.last,b.reason=nil,reason
end

-- Physics clock in seconds. Never synthesize missing readings after a stall.
-- Ignore duplicate ticks, break partial windows on gaps and shift boundaries.
function B.step(b,t,speed,gear,gas,brake,steer,reason,drive,braking,background,force,gain)
  if reason then B.interrupt(b,reason) return end
  if type(t)~='number' or t~=t or math.abs(t)==math.huge then B.interrupt(b,'clock') return end
  if b.gear and b.gear~=gear then B.interrupt(b,'shift') end
  b.gear=gear
  local dt=b.last and t-b.last
  if dt and (dt<0 or dt>.22) then B.interrupt(b,'gap') dt=nil end
  if dt and dt<.1-1e-6 then return end
  local kmh=tonumber(string.format('%.0f',speed))
  if not kmh or gear<1 or kmh<10 then B.interrupt(b,'slow') return end
  b.last,b.reason=t,'sampling'
  local k=R.push(b.model,t,kmh,gear,gas,brake,steer,drive,braking)
  if k then
    local counts=b.perGear[gear] or {0,0,0}
    b.perGear[gear]=counts
    counts[k]=counts[k]+1
    if background then b.bg=b.bg+1 else b.fg=b.fg+1 end
  end
  if not b.model.prev then B.interrupt(b,'invalid') return end
  if b.gain==gain then F.push(b.ffb,t,kmh,steer,gas,brake,force)
  else F.cut(b.ffb) b.ffb.status='gain' end
  return k
end
return B
