-- Diagnostic ACT replay only. Never import this into the driving plugin.
local T=dofile('AIDriver/tyre_state.lua')
local t=T.new()
local last
local function finish()
  local changed,review=T.cross(t,true)
  print(('%d %s %d %d %d %d %d %d'):format(last,t.mode,t.matched,t.votes,t.stats.flips,
    review and 1 or 0,t.suggest and 1 or 0,changed and 1 or 0))
end
for line in io.lines(arg[1]) do
  local lap,time,k,gear,g,b,s=line:match('^(%d+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)$')
  assert(lap)
  if last and last~=tonumber(lap) then finish() end
  last=tonumber(lap)
  T.sample(t,tonumber(time),tonumber(k),tonumber(gear),tonumber(g),tonumber(b),tonumber(s))
end
if last then finish() end
