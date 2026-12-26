-- Offline engineering only. Infer intervention sites from a clean reference
-- pass. A site identifies an experiment, never a desired vehicle speed.
local Z={}
local abs,min,max=math.abs,math.min,math.max
local function tail(rows,i,L)
  local n=#rows
  local quiet,run,prev=0,0,rows[i]
  for j=i+1,i+n-1 do
    local f=rows[(j-1)%n+1]
    local ds=(f.distance-prev.distance)%L
    if ds>L*.25 then return end
    run=run+ds
    if f.gas>.88 and f.brake<.01 and abs(f.steer)<.06 then quiet=quiet+ds
    else quiet=0 end
    -- Carry through linked bends until acceleration is established.
    if run>max(65,rows[i].speed*2) and quiet>max(40,f.speed*1.45) then
      return run, min(L*.12,max(40,f.speed*2))
    end
    if run>L*.6 then return end
    prev=f
  end
end

local function overlaps(a,b,L)
  return (a.start-b.start)%L<b.total+12 or (b.start-a.start)%L<a.total+12
end
local order={'line','build','corner','up','gas','light','down','rotate','point','release','joint','peak'}
function Z.pick(rows,L,round,history)
  local sites,chosen={},{}
  local priority={}
  for j=1,#order do priority[order[(round+j-2)%#order+1]]=j end
  local last={}
  local lift
  local function offer(i,kind,gear,quality)
    local f=rows[i]
    if last[kind] and f.time-last[kind]<1.4 then return end
    last[kind]=f.time
    local run,pad=tail(rows,i,L)
    if not run then return end
    local lead=(kind=='corner' or kind=='line') and max(65,f.speed*4) or max(34,f.speed*1.4)
    local span=lead+run
    if span+pad>=L*.9 then return end
    local key=kind..'-'..gear..'-'..math.floor(f.distance/40+.5)
    local h=history[key]
    if h and h.adopted then return end
    local rank=priority[kind]*10-quality
    if h and h.wins==1 then rank=rank-100 end
    if h then rank=rank+min(7,h.visits) end
    sites[#sites+1]={start=(f.distance-lead)%L,length=L,span=span,pad=pad,
      total=span+pad,lead=lead,kind=kind,gear=gear,at=f.distance,key=key,
      rank=rank,maxGap=.20,maxRate=180,speed=f.speed}
    -- Reserve one early slot for a stable, unbraked preview lift.
    -- A confirmed retest takes priority. Rotate after the first bracket.
    if kind=='gas' and round==1 and not h and f.filter=='none' and f.limit=='balance'
      and abs(f.steer)<.08 and (not lift or rank<lift.rank) then lift=sites[#sites] end
  end
  for i=2,#rows-1 do
    local f,p=rows[i],rows[i-1]
    if f.speed>7 and f.gear>0 then
      if f.brake>.05 and p.brake<=.05 and f.speed>14 then
        local peak=0
        for j=i,min(i+28,#rows) do
          if rows[j].time-f.time>1.25 then break end
          peak=max(peak,rows[j].brake)
        end
        if peak<.28 then offer(i,'light',0,2) end
        for _,k in ipairs({'point','build','release','joint','peak'}) do offer(i,k,0,min(6,f.speed/10)) end
      end
      local steer=abs(f.steer)
      if steer>.025 and steer>abs(p.steer) and steer>=abs(rows[i+1].steer)
          and f.speed>12 and f.gas<.95 then
        offer(i,'corner',math.floor(f.speed/10),min(6,f.speed/10))
        if f.left and f.right and max(-f.left,f.right)>.15 then
          local sign=f.steer>0 and 1 or -1
          if f.shock or (sign==1 and f.right<.12 or sign==-1 and -f.left<.12) then sign=-sign end
          offer(i,'line',sign==1 and 1 or 2,min(5,steer*15))
        end
      end
      if f.gas<.965 and p.gas>=.965 and f.brake<.01 and (not f.limit or f.limit=='balance' or f.limit=='power') then
        local low,braking,elapsed=f.gas,false,0
        for j=i,min(i+30,#rows) do
          if rows[j].time-f.time>.85 then break end
          elapsed=rows[j].time-f.time
          low=min(low,rows[j].gas)
          if rows[j].brake>.025 or rows[j].gear~=f.gear then braking=true end
        end
        if elapsed>=.65 and not braking and low<.88 then offer(i,'gas',f.gear,4*(1-low)) end
      end
      if p.gear>0 and f.gear~=p.gear then
        if f.gear==p.gear+1 then offer(i,'up',p.gear,1)
        elseif f.gear==p.gear-1 then
          offer(i,'down',p.gear,4/p.gear)
          if abs(f.steer)>.025 and f.brake>.06 then offer(i,'rotate',p.gear,4/p.gear) end
        end
      end
    end
  end
  if lift then lift.rank=0 end
  table.sort(sites,function(a,b) return a.rank<b.rank or a.rank==b.rank and a.at<b.at end)
  for _,z in ipairs(sites) do
    local clear=true
    for _,other in ipairs(chosen) do if overlaps(z,other,L) then clear=false break end end
    if clear then chosen[#chosen+1]=z end
    if #chosen>=6 then break end
  end
  return chosen
end
return Z
