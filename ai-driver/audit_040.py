"""Read one archived AC result, ACT and rolling CSP journal. Never join by wall-clock guesses."""
import argparse
import collections
import json
import re
import struct
from pathlib import Path
from grip_report import sessions,summarize


def audit(root):
    raw=(root/'aim/telemetry_dump.act').read_bytes()
    def channel(name):
        i=raw.index(name.encode()+b'\0')
        rate,n=struct.unpack_from('<II',raw,i+36)
        if rate not in (20,100) or n<2 or i+1068+4*n>len(raw):
            raise ValueError(name)
        return struct.unpack_from(f'<{n}f',raw,i+1068)[::rate//20]
    gear,speed,rpm,beacon,position=[channel(k) for k in ('GEAR','SPEED','RPMS','LAP_BEACON','SPLINE_POSITION')]
    laps=json.loads((root/'out/race_out.json').read_text())['sessions'][0]['laps']
    edges=[i for i in range(1,len(beacon)) if beacon[i]!=beacon[i-1]]
    if not laps or len(edges)!=len(laps):
        raise ValueError('Missing timing evidence')
    rows=[]
    for n,(lap,end) in enumerate(zip(laps,edges)):
        start=edges[n-1] if n else end-round(lap['time']/50)
        if start<1 or abs((end-start)*50-lap['time'])>55 or position[start]>.02 or position[end]>.02:
            raise ValueError('Unmatched lap')
        rows.append(dict(lap=n+1,ms=lap['time'],gears=sorted(set(gear[start:end])),
                         max_kmh=round(max(speed[start:end])*3.6,2),
                         first_fraction=gear[start:end].count(1)/(end-start)))
    runs=[]
    for i,g in enumerate(gear):
        if i==0 or gear[i-1]!=g:
            runs.append([g,i,i])
        runs[-1][2]=i+1
    longest=max((x for x in runs if x[0]==1),key=lambda x:x[2]-x[1])
    journal=(root/'AIDriver.ini').read_text(encoding='utf8')
    events={(int(s),int(k)):(float(t),msg.strip("'")) for s,k,t,msg in
            re.findall(r"(?:^|=')(\d+)\.(\d+) ([\d.]+) (.+)",journal,re.M)}
    newest=max(k[0] for k in events)
    ev=[events[k] for k in sorted(events) if k[0]==newest]
    counts=collections.Counter(msg.split(' offset=')[0] for t,msg in ev if msg.startswith('recovery='))
    tail=ev[next((i for i in reversed(range(len(ev))) if ev[i][1].startswith('Start ')),0):]
    evidence=[(t,msg) for t,msg in tail if msg.startswith(('Start ','incident ','recovery=Stopped',
                  'recovery=Reset','recovery=Complete'))]
    with (root/'logs/custom_shaders_patch.log').open(encoding='utf8',errors='replace') as f:
        captures=[summarize(b) for b in sessions(f)]
    return dict(laps=rows,first_interval_seconds=[x/20 for x in longest[1:]],
                negative_rpm_seconds=sum(1 for g,v in zip(gear,rpm) if g==1 and v<0)/20,
                journal_id=newest,recovery=counts,evidence=evidence,
                log=[{k:v for k,v in x.items() if k not in ('actions','missing')} for x in captures])


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('folder',type=Path)
    print(json.dumps(audit(p.parse_args().folder),indent=2))
