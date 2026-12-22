"""Audit 0.4.1 AC trials by timed lap and paired channels, not by file order."""
import csv
import json
from collections import Counter
from pathlib import Path
from hashlib import sha256
from live_report import read_act

def describe(gas):
    partial=[g for g in gas if .01<g<.99]
    bins=Counter(round(g*100) for g in partial)
    def pct(n,d): return round(100*n/d,2) if d else ''
    return dict(n=len(gas),partial=len(partial),bins=len(bins),
                mode=bins.most_common(1)[0][0] if bins else '',
                plateau40_45_pct=pct(sum(.395<=g<.455 for g in partial),len(partial)),
                full_pct=pct(sum(g>=.99 for g in gas),len(gas)))

def analyse(folder):
    folder=Path(folder)
    for line in (folder/'sha256.txt').read_text().splitlines():
        digest,name=line.split('  ',1)
        if sha256((folder/name).read_bytes()).hexdigest()!=digest: raise ValueError(name)
    runs=json.loads((folder/'stints.json').read_text(encoding='utf8'))
    result=json.loads((folder/'out/race_out.json').read_text(encoding='utf8'))
    laps=result['sessions'][0]['laps']
    clock=[int(lap['time']) for lap in laps]
    if clock!=[int(x['ACms']) for run in runs for x in run['laps']]:
        raise ValueError(f'{folder}: AC timing and driver crossings differ')
    series=[dict(ms=ms,count=i+1) for i,ms in enumerate(clock)]
    read_act(folder/'aim/telemetry_dump.act',series,allow_first=True)
    offset=0
    for idx,run in enumerate(runs,1):
        if not run['parked']: raise ValueError('Missing parked event')
        with (folder/'analysis'/f'trace-{idx}.csv').open() as f:
            trace=list(csv.DictReader(f))
        for j,lap in enumerate(run['laps']):
            actual=series[offset+j]['actual']
            if not j: continue
            frames=[x for x in trace if int(float(x['lap']))==int(lap['count'])-1 and x['reason'] not in ('pit','finish')]
            row=dict(run=folder.name,car=run['car'],track=run['layout'],policy=run['policy'],
                     attempt=j,ms=lap['ACms'],pace=lap['used'],valid=lap['valid'],why=lap['why'],
                     slip=lap['slip'],memory=lap['memory'],max_kmh=max(x[1] for x in actual),
                     peak_brake=max(x[5] for x in actual),gear_changes=sum(x[3]!=y[3] for x,y in zip(actual,actual[1:])),
                     front_lock_rows=sum(min(float(x[w+'_ratio']) for w in ('FL','FR'))<-.5 and float(x['v'])>10 for x in frames))
            for name,gas in [('cmd',[float(x['gasCmd']) for x in frames]),
                             ('observed',[float(x['gas']) for x in frames]),
                             ('act',[x[4]/100 for x in actual])]:
                row.update({name+'_'+k:v for k,v in describe(gas).items()})
            yield row
        offset+=len(run['laps'])

if __name__=='__main__':
    import argparse
    p=argparse.ArgumentParser()
    p.add_argument('folders',type=Path,nargs='+')
    p.add_argument('--csv',type=Path)
    args=p.parse_args()
    rows=[row for folder in args.folders for row in analyse(folder)]
    if args.csv:
        with args.csv.open('w',newline='') as f:
            w=csv.DictWriter(f,fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
    for row in rows:
        print(*(row[k] for k in ('car','track','policy','attempt','ms','valid','pace','cmd_n','cmd_plateau40_45_pct','act_plateau40_45_pct','act_full_pct','front_lock_rows')))
