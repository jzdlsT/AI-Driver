"""Self-observation regression. Generate dashboard digits, never labels for training."""
import unittest
import test_041

class Response(unittest.TestCase):
    lua=test_041.DynamicsTest.lua

    def test_self_calibration(self):
        self.lua("""
local R=require('./response')
local m=R.new()
local function drive(gear,gas,brake,steer,net)
  for j=1,40 do
    R.cut(m)
    for i=0,6 do
      local speed=36+net*(i*.1-.25)+j*.019
      R.push(m,i*.1,math.floor(speed*3.6+.5),gear,gas,brake,steer,5,10)
    end
  end
end
drive(3,1,0,0,7.4)
drive(3,0,0,0,-1.8)
drive(3,0,.7,0,-10.9)
drive(3,1,0,.2,3.4)
local a,b,c,t,u,v=R.predict(m,130,3,0,5,10)
print('Readout forecast',a,b,c,'support',t,u,v)
assert(m.n>=150 and math.abs(a-8.07)<.45 and math.abs(b-13)<.85 and math.abs(c-1.8)<.3)
local a4,b4=R.predict(m,130,4,0,5,10)
assert(a4==5 and math.abs(b4-13)<.85) -- unseen gear falls back to pooled brakes
assert(R.predict(m,130,3,.2,5,10)<5)
assert(R.predict(m,40,3,0,5,10)==5)
local copy=assert(R.decode(R.encode(m)))
assert(math.abs(R.predict(copy,130,3,0,5,10)-a)<1e-6 and not copy.prev)
assert(not R.decode('dash1|12|0|1|11000,1,nan,1'))
assert(not R.decode(R.encode(m)..'|') and not R.decode('teacher1:'))
-- Independent, unseen speeds. Check actual forecast, not fit residuals.
local new,old=0,0
for _,v0 in ipairs({34.2,35.15,36.85,37.1}) do
  local actual=8.07-.18-.00038*v0*v0
  local drag=.18+.00038*v0*v0
  new=new+math.abs(actual-(R.predict(copy,math.floor(v0*3.6+.5),3,0,5,10)-drag))
  old=old+math.abs(actual-(5-drag))
end
print('Synthetic held-out acceleration MAE prior/model',old/4,new/4)
assert(new<old*.4)
""")

    def test_interruptions(self):
        self.lua("""
local R=require('./response')
local m=R.new()
for i=1,50 do
  R.push(m,i/10,80+i,i%2+1,1,0,0,5,10)
end
assert(m.n==0 and m.gaps>0)
for _,arg in ipairs({0/0,math.huge,-1,100.1}) do
  R.push(m,6,arg,1,1,0,0,5,10)
  assert(not m.prev)
end
for i=1,10 do R.push(m,i,80+i,1,1,0,0,5,10) end
R.push(m,10.1,81,1,.9,.1,0,5,10)
assert(not m.prev and m.n==0)
""")

    def test_no_hidden_state(self):
        self.lua("""
local R=require('./response')
local function train(hidden)
  ac=setmetatable({},{__index=function() error('no SDK reads allowed') end})
  local m=R.new()
  for i=0,50 do
    car={speedMs=hidden,grip=hidden,acceleration=hidden,position=hidden}
    R.push(m,i/10,80+i,3,1,0,0,5,10)
  end
  assert(m.n>0)
  return R.encode(m)
end
assert(train(12)==train(9876))
""")
