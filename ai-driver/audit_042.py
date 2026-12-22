"""Reproduce the 013 case study from the archived Zandvoort session only."""
import csv
import json
import re
from pathlib import Path
from live_report import read_act
from matrix_report import analyse
from test_driver import execute
from update_022 import package_files
from package_app import FILES_042

ROOT=Path(__file__).resolve().parents[1]
FOLDER=ROOT/'build/ai/run-20261221-013747'


def replay(trials):
    # Compare only the proposal. There is no lap result for the unclipped value.
    source=package_files('0.4.2',FILES_042)['pace_search.lua'].decode('utf8')
    assert source.count('local floor,ceil=.78,1.28')==1
    uncapped=source.replace('local floor,ceil=.78,1.28','local floor,ceil=.78,math.huge')
    for label,code in [('release',source),('diagnostic',uncapped)]:
        for offset in [0,15]:
            steps=[]
            for row in trials[offset:offset+13]:
                exposure=float(row['exposure'])
                steps.append(f"s.exposure={exposure}; x=P.update(s,x,{{ms={row['ms']},valid=true}})")
                if row['attempt']<13:
                    steps.append(f"assert(math.abs(x-{float(row['next'])})<.0001)")
            steps.append("assert(x==1.28)" if label=='release' else "assert(x>1.28)")
            steps.append(f"print('{label}', '{trials[offset]['policy']}', x)")
            execute("local P=(function()\n"+code+"\nend)()\nlocal s,x=P.new(.92),.92\n"+'\n'.join(steps))


def audit():
    verified=list(analyse(FOLDER))  # verify original hashes, timing and ACT beacons
    assert len(verified)==30 and all(v['valid']=='true' for v in verified)
    log=(FOLDER/'logs/custom_shaders_patch.log').read_text(encoding='utf8',errors='replace')
    searches=[dict(re.findall(r'(\w+)=([^\s]+)',line)) for line in log.splitlines()
              if 'AIDriver search decision=' in line]
    assert len(searches)==30
    stints=json.loads((FOLDER/'stints.json').read_text(encoding='utf8'))
    laps=[dict(ms=int(v['ACms']),count=int(v['count'])) for r in stints for v in r['laps']]
    read_act(FOLDER/'aim/telemetry_dump.act',laps,allow_first=True)
    result=[]
    for i,(v,decision) in enumerate(zip(verified,searches)):
        lap=laps[int(i>=15)*16+v['attempt']]
        assert lap['ms']==int(v['ms']) and abs(float(v['pace'])-float(decision['used']))<.00051
        segment=[x for x in lap['actual'] if .337<x[0]<.377]
        pulse=[x for x in segment if x[5]>1]
        result.append(dict(policy=v['policy'],attempt=v['attempt'],ms=v['ms'],
            **{k:decision[k] for k in ('used','next','accepted','upper','decision','exposure')},
            memory=v['memory'],max_slip=v['slip'],photo2_brake_pct=max(x[5] for x in segment),
            photo2_brake_s=round(len(pulse)/20,2),photo2_min_kmh=min(x[1] for x in segment),
            photo2_exit_kmh=segment[-1][1]))
    replay(result)
    for i in (1,2):
        with (FOLDER/f'analysis/trace-{i}.csv').open(encoding='utf8') as f:
            trace=list(csv.DictReader(f))
        apex=[x for x in trace if .49<float(x['s'])<.52]
        main=sum(all(int(float(x[k+'_section']))==2 for k in ['FL','FR','RL','RR']) for x in apex)
        print('Stint',i,'photo 3 road-only samples',main,'/',len(apex))
    return result


if __name__=='__main__':
    rows=audit()
    out=ROOT/'reports/013-042-laps.csv'
    with out.open('w',encoding='utf8',newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0]),lineterminator='\n')
        w.writeheader()
        w.writerows(rows)
