package.path='./AIDriver/?.lua;'..package.path
local B=require('./benchmark')
local saved={}
local function storage(layout,k)
  saved[k]=saved[k] or layout
  return saved[k]
end
local db=B.open(storage)
local function fresh(profile)
  local b=B.new()
  B.prepare(b,db,storage,profile or 'A','dry',true,function() end)
  return b
end
local model={n=43,mae=.37}
local b=fresh()
assert(not b.previous and B.view(nil,db).state=='未完成')
B.note(b,'guard at=51 hit=1')
B.note(b,'guard at=52 hit=2')
B.note(b,'guard approach=1')
B.note(b,'group id=1 result=win')
B.note(b,'group id=2 result=hold')
B.note(b,'group id=1 result=unobserved')
B.note(b,'group id=1 result=unmatched')
B.note(b,'group id=1 result=interrupted')
B.note(b,'group id=1 adopted=3')
B.note(b,'interrupt reason=finish failures=0 disabled=true')
assert(b.guards==2 and b.repeats==1 and b.wins==1 and b.pairs==2 and b.unseen==1)
assert(b.unmatched==1 and b.aborted==1 and b.adopted==1 and not b.disabled)
b.pitTime=12.75
for i=1,30 do
  B.lap(b,i,100000-i*100,i~=5,i==5,model)
  B.lap(b,i,1,true,false,model)
  if i==9 then assert(not b.avg and not b.best5) end
  if i==10 then assert(b.avg==99200 and b.best5==99200) end
end
assert(b.n==30 and b.rescue==1 and b.valid==29 and b.best==97000)
assert(b.avg==97200 and math.abs(b.sd-141.42136)<.001)
assert(db.rows:find('第 5 圈|无效') and db.rows:find('12.75 s') and db.rows:find('96.7%%'))
assert(db.state=='完成' and b.ref.best==97000)
B.close(b,'park')
local c=fresh()
assert(c.previous.best==97000 and c.previous.five==97200 and c.previous.valid==29 and c.previous.guards==2)
B.lap(c,1,50000,true,false,model)
B.close(c,'manual')
assert(db.state=='中断' and c.ref.best==97000)
local d=fresh()
d.changed=true
for i=1,30 do B.lap(d,i,65000,true,false,model) end
assert(d.ref.best==97000 and not d.rows:find('最快差值'))
local e=fresh('different')
assert(not e.previous)
for i=1,30 do B.lap(e,i,0,false,false,model) end
assert(e.ref.best==0 and not e.best and not e.avg)
local f=fresh()
for i=1,30 do B.lap(f,i,96000,true,false,model) end
assert(f.rows:find('最快差值|-1.000 s',1,true) and f.ref.best==96000)
print('PASS benchmark budget, invalid laps, repeated guards, stability, comparisons and interruption')
