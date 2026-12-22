"""Snapshot a solo practice without changing AC. Separate live logs from post-exit files."""
from pathlib import Path
from hashlib import sha256
from datetime import datetime
import argparse
import csv
import json
import re
import shutil
import time

from check_laps import documents, read_session
from grip_report import export
from package_app import OUT

LOG='logs/custom_shaders_patch.log'
STATE='cfg/extension/state/lua/app/AIDriver.ini'
def events(text):
    runs=[]
    for line in text.splitlines():
        if 'AIDriver ' not in line: continue
        item=line.partition('AIDriver ')[2].strip()
        row=dict(re.findall(r'(\w+)=([^\s]+)',item))
        if item.startswith('policy='):
            runs.append(dict(policy=row['policy'],goal=int(row['trainingGoal']),laps=[],events=[],parked=False))
        if not runs: continue
        run=runs[-1]
        if item.startswith('| Start '):
            run.update(car=item.split()[2],layout=item.split()[3])
        if item.startswith('| CROSS '):
            run['laps'].append(row)
        if item.startswith('| Parked in pits'): run['parked']=True
        if item.startswith(('transfer ','electronics ','shift timeout','recovery=','incident ','training attempt',
                            'return to pits','finish ','memory prior','| Parked','| Start','| Ready','| Closed',
                            'edge ','| Car reset','| Session reset','| Brake takeover','| Throttle takeover')):
            run['events'].append(item)
    return runs

def telemetry(folder,runs):
    """One row per attempt, including outlaps and failures. Use only sampled windows."""
    rows=[]
    for n,run in enumerate(runs,1):
        path=folder/'analysis'/f'trace-{n}.csv'
        if not path.exists(): continue
        with path.open(encoding='utf-8') as file:
            series=list(csv.DictReader(file))
        for crossing in run['laps']:
            lap=int(crossing['count'])-1
            frames=[x for x in series if float(x['lap'])==lap and x['reason'] not in ('pit','finish')]
            t1=[x for x in frames if .002<float(x['s'])<.145]
            kink=[x for x in frames if .462<float(x['s'])<.468]
            if not t1: continue
            brakes=[x for x in t1 if float(x['brake'])>.05]
            idx=0
            starts=[]
            for x in t1:
                if not idx and float(x['brake'])>.05:
                    starts.append(round(float(x['s']),5))
                    idx=1
                elif float(x['brake'])<.01: idx=0
            def gear(x): return int(float(x['gear']))
            shifts=[]
            for j in range(1,len(t1)):
                g=gear(t1[j])
                if g<1 or g>=gear(t1[j-1]): continue
                peak=max(float(x['rpm']) for x in t1[j:j+6] if gear(x)==g)
                shifts.append(f"{g+1}-{g}@{float(t1[j]['v'])*3.6:.1f}/{peak:.0f}")
            rows.append(dict(stint=n,policy=run['policy'],lap=lap,ms=crossing['ACms'],
                valid=crossing['valid'],reason=crossing.get('why'),pace=crossing.get('used'),
                saved=crossing.get('memory'),starts=' '.join(map(str,starts)),
                first_kmh=round(float(brakes[0]['v'])*3.6,1) if brakes else None,
                peak_pct=round(max(float(x['brake']) for x in t1)*100,1),
                min_kmh=round(min(float(x['v']) for x in t1)*3.6,1),
                kink_pct=round(max(float(x['brake']) for x in kink)*100,1) if kink else None,
                downshifts=' '.join(shifts),t1_rows=len(t1),kink_rows=len(kink)))
    if rows:
        with (folder/'attempts.csv').open('x',newline='') as f:
            w=csv.DictWriter(f,fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
    return rows

def snapshot(src,folder,final=False):
    folder.mkdir(exist_ok=False,parents=True)
    paths=[LOG,'logs/log.txt','cfg/assists.ini',STATE]
    if final: paths+=['aim/telemetry_dump.act','out/race_out.json']
    sums=[]
    for rel in paths:
        origin=src/rel
        if not origin.is_file(): continue
        dest=folder/('AIDriver.ini' if rel==STATE else rel)
        dest.parent.mkdir(exist_ok=True,parents=True)
        shutil.copy2(origin,dest)
        sums.append(sha256(dest.read_bytes()).hexdigest()+'  '+dest.relative_to(folder).as_posix())
    (folder/'sha256.txt').write_text('\n'.join(sums)+'\n')
    runs=events((folder/LOG).read_text('utf8',errors='replace'))
    (folder/'stints.json').write_text(json.dumps(runs,ensure_ascii=False,indent=2),encoding='utf8')
    if final:
        (folder/'audit.json').write_text(json.dumps(read_session(folder),indent=2),encoding='utf8')
    info=export(folder/LOG,folder/'analysis')
    telemetry(folder,runs)
    print(folder,[(r['policy'],[v['ACms'] for v in r['laps']],r['parked']) for r in runs],
          [(i['rows'],i['end'],i['integrity']) for i in info],flush=True)
    return runs

def monitor(src,count,seconds):
    stop=time.monotonic()+seconds
    while True:
        runs=events((src/LOG).read_text('utf8',errors='replace'))
        if len(runs)>=count and runs[count-1]['parked']: break
        if time.monotonic()>stop: raise TimeoutError('No confirmed pit return')
        time.sleep(4)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--wait',type=int,default=0,help='stint number to wait for')
    p.add_argument('--timeout',type=int,default=1500)
    p.add_argument('--final',action='store_true',help='only after AC has exited and flushed ACT and results')
    a=p.parse_args()
    src=documents()
    if a.wait: monitor(src,a.wait,a.timeout)
    if a.final:
        for rel in ('aim/telemetry_dump.act','out/race_out.json'):
            if abs((src/rel).stat().st_mtime-(src/LOG).stat().st_mtime)>60:
                raise SystemExit('Result timestamp mismatch, preserve logs separately with live mode')
    folder=OUT/(('run-' if a.final else 'live-')+datetime.now().strftime('%Y%m%d-%H%M%S'))
    snapshot(src,folder,a.final)
