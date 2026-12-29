-- Five seconds of observed controls, sampled independently of render rate.
local T={seconds=5,capacity=152}
function T.new() return {head=0,count=0,now=0,due=0} end
function T.sample(a,dt,gas,brake,reset)
  if reset or dt>.25 then a.head,a.count,a.now,a.due=0,0,0,0 end
  if dt<=0 or reset or not gas or not brake then return end
  a.now=a.now+dt
  if a.now<a.due then return end
  a.due=a.now+.04
  a.head=a.head%T.capacity+1
  local q=a[a.head] or {}
  q.t,q.g,q.b=a.now,math.max(0,math.min(1,gas)),math.max(0,math.min(1,brake))
  a[a.head]=q
  a.count=math.min(a.count+1,T.capacity)
end
function T.each(a,visit)
  if not a then return end
  for i=a.count,1,-1 do
    local q=a[(a.head-i)%T.capacity+1]
    local u=1-(a.now-q.t)/T.seconds
    if u>=0 then visit(u,q.g,q.b) end
  end
end
return T
