"""Read-only diagnostics for matched cold runs. No training or parameter export."""
import csv
import re
import sys
from pathlib import Path
from statistics import mean


def review(folder):
    meta = dict(s.split('=', 1) for s in (folder/'session.txt').read_text('utf8').splitlines() if '=' in s)
    with (folder/'laps.csv').open() as f:
        laps = list(csv.DictReader(f))
    budget={'O':40,'N':40,'O5':5,'N5':5}.get(meta['mode'])
    if len(laps)!=budget or 'reason=Parked in pits' not in (folder/'end.txt').read_text('utf8'):
        raise ValueError('Expected a complete archived cold run')
    times = [int(row['time_ms'])/1000 for row in laps]
    for i,row in enumerate(laps,1):
        if int(row['attempt'])!=i or (i<=5 or i>35) and (row['eligible']!='1' or row['valid']!='1' or row['clock_gap']!='0'):
            raise ValueError('Missing or ineligible checkpoint')
    print(meta['mode'], 'first five', mean(times[:5]))
    if budget>5:
        print('last five',mean(times[-5:]))
    changes = []
    for path in sorted(folder.glob('[0-9]*.log')):
        for match in re.finditer(r'practice asked=(\d+) observed=(\d+) faster=(\d+)',path.read_text('utf8')):
            changes.append(tuple(map(int,match.groups())))
    print('scored reports',len(changes),'second report',changes[1:2],'totals',list(map(sum,zip(*changes))))
    if meta['track']!='ks_zandvoort':
        return meta, times, None
    # Same approximate gates as sectors.lua. Interpolate crossing times only.
    gates = (.474,.715)
    buckets = [[] for _ in range(5)]
    for path in sorted(folder.glob('[0-9]*.csv')):
        with path.open() as f:
            rows=csv.reader(f)
            h=next(rows)
            a,x,t=[h.index(k) for k in ('attempts','spline','lap_ms')]
            for row in rows:
                i=int(row[a])-(budget-5)
                if 0<=i<5:
                    buckets[i].append((float(row[x]),float(row[t])*.001))
    out=[]
    for total,points in zip(times[-5:],buckets):
        stamps=[0.]
        for gate in gates:
            [(x,t,u,v)]=[(x,t,u,v) for (x,t),(u,v) in zip(points,points[1:]) if x<=gate<u and 0<v-t<.3]
            stamps.append(t+(gate-x)*(v-t)/(u-x))
        stamps.append(total)
        out.append([b-a for a,b in zip(stamps,stamps[1:])])
    sectors=list(map(mean,zip(*out)))
    print('UI splits', [round(x,3) for x in sectors])
    return meta,times,sectors


if __name__=='__main__':
    (o,a,s),(n,b,t)=[review(Path(path)) for path in sys.argv[1:]]
    if (o['mode'],n['mode']) not in (('O','N'),('O5','N5')) or any(o[k]!=n[k] for k in ('version','profile','conditions','track','wear','shadow','queue')):
        raise ValueError('Not a matched O/N pair')
    print('N-O short' if len(a)==5 else 'N-O last five',round(mean(b[-5:])-mean(a[-5:]),4))
    if s and t:
        print('N-O splits',[round(y-x,3) for x,y in zip(s,t)])
