-- Read length-limited hex on stdin only. Never execute files from the game.
local Pit=require('./AIDriver/pit_exit')
for row in io.lines() do
  local data=row:gsub('%x%x',function(v) return string.char(tonumber(v,16)) end)
  if arg[1]=='main' then
    local ok,result=pcall(Pit.checkMain,data)
    print(ok and result or '格式')
  else
    local ok,route=pcall(Pit.decode,data)
    print(ok and tostring(#route) or '0')
  end
end
