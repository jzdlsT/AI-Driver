-- Two offline runs of the same plant. No simulator connection or controls.
-- Select "067" only here, never in the production adapter.
package.path='./AIDriver/?.lua;'..package.path
local arm=arg[1]
assert(arm=='067' or arm=='068' or arm=='detail')
if arm=='067' then
  local T=require('./trials')
  local enable=T.enablePractice
  T.enablePractice=function(t) enable(t) end
end
if arm=='detail' then
  require('./group_search').cross=function(m) m.round=(m.round or 0)+1 m.groups={} end
end
arg[1]='standard'
dofile('compare_062.lua')
