-- Disable one decision stage at a time, retaining identical observations.
package.path='./AIDriver/?.lua;'..package.path
local A=require('./axle_budget')
local mode=arg[1]
local split=A.split
local n,gas,stop=0,0,0
A.split=function(a,c,u,g,b,f)
  local x,y=split(a,c,u,g,b,f)
  n=n+1
  gas,stop=gas+math.abs(x-g),stop+math.abs(y-b)
  if mode=='prior' or mode=='pedal' then return g,b end
  return mode=='brake' and g or x,mode=='drive' and b or y
end
if mode=='prior' or mode=='split' then A.pedal=function(_,g) return g end end
local layout,plant,budget=arg[2],arg[3],arg[4]
arg={'compare',layout,plant,'self','summary',budget}
dofile('test_loop_050.lua')
print('AXLES',mode,n,gas,stop)
