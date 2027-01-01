"""Evaluate the packaged frozen observer on entire engineering archives. No fitting."""
import csv
import math
import sys
from pathlib import Path
from export_076 import run


def replay(folder):
    meta = dict(x.split('=', 1) for x in (folder/'session.txt').read_text('utf8').splitlines() if '=' in x)
    base = int(meta['start_ac_lap'])
    budget = len((folder/'laps.csv').read_text('utf8').splitlines()) - 1
    script = ["local S=require('./shadow'); local s=S.new(); local function feed(rows)",
              "for _,a in ipairs(rows) do if #a==0 then S.cut(s) else S.tick(s,table.unpack(a)) end end end"]
    prev = None
    seq = 0
    for f in sorted(folder.glob('[0-9]*.csv')):
        batch = []
        with f.open(encoding='utf8') as fp:
            reader = csv.reader(fp)
            header = next(reader)
            cols = [header.index(x) for x in ('physics_ms','speed_kmh','gas_cmd','brake_cmd','steer_cmd')]
            flags = [header.index(x) for x in ('clock_gap','rescue','pit','finish','discontinuity','in_lane')]
            for row in reader:
                seq += 1
                if int(row[0]) != seq:
                    raise ValueError('missing samples')
                lap = int(row[4])-base
                if lap != prev:
                    batch.append('{}')
                    prev = lap
                if lap < 1 or lap > budget or any(row[j]=='1' for j in flags):
                    batch.append('{}')
                    continue
                values = [float(row[j]) for j in cols]
                assert all(map(math.isfinite, values))
                batch.append('{' + ','.join(map(str, values)) + '}')
        script.append('feed({' + ','.join(batch) + '})')
    script.append("""for _,g in ipairs({s.all,s.power,s.brake,s.turn}) do
        print(g.n,g.sum[1]/g.n,g.sum[2]/g.n,g.sum[3]/g.n,g.sum[4]/g.n)
    end
    S.report(s,function(k,v) if k:find('P95') then print(v:match('/ (.+)$')) end end)""")
    print(folder.name,meta['mode'],seq)
    lines = run('\n'.join(script)).splitlines()
    for i,k in enumerate(['all','power','brake','turn']):
        print(k, *[round(float(x),3) for x in lines[i].split()], 'p95', *lines[4+i*4:8+i*4])


if __name__ == '__main__':
    for path in sys.argv[1:]:
        replay(Path(path))
