"""Run both verified releases on identical synthetic straight approaches."""
from test_driver import execute
from update_022 import package_files


CASE = """
local D=controller()
local function approach(initial)
  local t={p={},n=1000,length=2000,step=2,
           vehicle={wheelbase=2.67,lock=.279,thrust=6.5,launch=.33,braking=10.6,lateral=6.2}}
  -- Same 72 km/h curvature constraint. Hold the approach speed until
  -- braking starts, then let brake, throttle and drag determine velocity.
  local entry=800
  for i=0,999 do
    local corner=i>=400 and i<440
    t.p[i]={x=i*2,z=0,k=corner and 6.2*.92/400 or 0,ds=2}
  end
  local c={x=400,z=0,v=initial/3.6,fx=1,fz=0,gear=3,slip=0,spin=0,grip=1,out=0}
  local d=D.new(t,.92)
  local onset,peak,gas=nil,0,0
  for i=1,4000 do
    c.s=c.x/t.length
    D.step(d,c,.01)
    if not onset and d.brake>.05 then onset=entry-c.x end
    gas=math.max(gas,d.gas)
    peak=math.max(peak,d.brake)
    if onset then
      c.v=c.v+.01*(6.5*d.gas-10.6*d.brake-.18-.00038*c.v*c.v)
    end
    c.x=c.x+c.v*.01
    if c.x>=entry then break end
  end
  assert(onset and c.x>=entry)
  print(('%s,%d,%.2f,%.4f,%.4f,%.2f'):format(version,initial,onset,gas,peak,c.v*3.6))
end
for _,v in ipairs({100,130,150,210}) do approach(v) end
"""


if __name__ == '__main__':
    print('version,approach_kmh,braking_distance_m,max_gas,max_brake,entry_kmh',flush=True)
    for version in ('0.2.4','0.2.5'):
        source=package_files(version)['driver.lua'].decode('utf8')
        execute(f"local version='{version}'\nlocal function controller()\n{source}\nend\n"+CASE)
