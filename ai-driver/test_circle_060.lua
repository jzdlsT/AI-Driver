-- Wide constant-radius circuit. Reproduce the low-demand loss of
-- actuator feedback, then test pit handoffs far from the raw spline.
length=math.pi*360
points={}
for i=0,639 do
  local a=2*math.pi*i/640
  points[i+1]={-180*math.sin(a),180*(1-math.cos(a)),7,7}
end
dofile('test_driver.lua')
