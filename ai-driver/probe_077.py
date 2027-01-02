"""Approximate lap 1/2 sensitivity, not a simulator or policy rollout.
Spatial bins have deliberately different resolutions. Binding is assumed
where changed actions are observed because 20 Hz logs lack exact touch bits.
"""
import sys
import csv
from pathlib import Path
from export_076 import run, vector


def probe(folder):
    meta=dict(s.split('=',1) for s in (folder/'session.txt').read_text('utf8').splitlines() if '=' in s)
    laps=[[],[]]
    for path in sorted(folder.glob('[0-9]*.csv')):
        with path.open() as f:
            stream=csv.reader(f)
            h=next(stream)
            cols=[h.index(k) for k in ('spline','lap_ms','speed_kmh','gas_cmd','brake_cmd','gas','brake','steer_cmd')]
            stop=False
            for row in stream:
                lap=int(row[4])-int(meta['start_ac_lap'])
                if lap>2:
                    stop=True
                    break
                if lap in (1,2):
                    laps[lap-1].append([float(row[j]) for j in cols])
        if stop:
            break
    code=["local P=require('./practice')"]
    for lap,points in enumerate(laps,1):
        assert len(points)>500
        code.append('local rows%d={'%lap+','.join(map(vector,points))+'}')
    code.append("""
local A=require('./adaptive')
local original=A.evaluate
for _,n in ipairs({60,78,100}) do
  for _,linked in ipairs({false,true}) do
    A.evaluate=function(m,c,old,r,acted,gain,dg,db,upstream)
      return original(m,c,old,r,acted,gain,dg,db,linked and upstream)
    end
  local m=P.new(n*55,function() end)
  m.adaptive=true
  m.support=.5
  for lap,rows in ipairs({rows1,rows2}) do
    for _,r in ipairs(rows) do
      P.sample(m,{distance=r[1]*n*55,time=r[2]*.001,speed=r[3]/3.6,
        gas=r[4],brake=r[5],observedGas=r[6],observedBrake=r[7],steer=r[8]})
    end
    if lap==2 then for _,c in pairs(m.cells) do if c.pending then c.used=true end end end
    P.cross(m,40-lap)
  end
  local e=m.evidence
  print(n,linked,e.accepted or 0,e.linked or 0,e.entry or 0)
  end
end
""")
    print(meta['mode'],'bins joint accepted linked mismatched')
    print(run('\n'.join(code)))


if __name__=='__main__':
    for d in sys.argv[1:]:
        probe(Path(d))
