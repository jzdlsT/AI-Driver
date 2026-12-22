"""Read AD40 telemetry from one CSP log. Never join across missing rows or control handovers."""
import argparse
import csv
import json
import math
from collections import Counter
from pathlib import Path
from statistics import mean, median
from check_laps import documents


def sessions(lines):
    block=None
    for text in lines:
        if 'AD40|' not in text:
            continue
        line=text.split('AD40|',1)[1].strip()
        tag,_,payload=line.partition('|')
        if tag=='BEGIN':
            if block:
                block['end']='interrupted'
                yield block
            meta=payload.split('|')
            block=dict(meta=meta,errors=int(len(meta)!=4),rows=[],fields=[],end='missing')
        elif block and tag=='FIELDS':
            block['fields']=payload.split(',')
        elif block and tag=='ROW':
            fields=block['fields']
            parts=payload[:-1].split(',')
            if not payload.endswith('|') or len(parts)!=len(fields) or 'seq' not in fields:
                block['errors']+=1
                continue
            row=dict(zip(fields,parts))
            try:
                for key,value in row.items():
                    if key in ('limit','plan','reason'):
                        continue
                    row[key]=float(value) if value else None
                    if row[key] is not None and not math.isfinite(row[key]):
                        raise ValueError
                if not {'ms','s','gasCmd','brakeCmd','brake','gear','v','reason','lap','valid','compound',
                        'absMode','tcMode','grip','limit','feedback','feedforward','target','v200'}<=row.keys():
                    raise ValueError
                if row['seq']!=len(block['rows'])+1:
                    block['errors']+=1
                block['rows'].append(row)
            except (ValueError,KeyError):
                block['errors']+=1
        elif block and tag=='END':
            seq,_,block['end']=payload.partition('|')
            if seq!=str(len(block['rows'])):
                block['errors']+=1
            yield block
            block=None
    if block:
        yield block


def continuous(a,b):
    return (a['ms'] is not None and b['ms'] is not None and 0<b['ms']-a['ms']<=75
            and b['seq']==a['seq']+1 and a['s'] is not None and b['s'] is not None
            and abs((b['s']-a['s']+.5)%1-.5)<.02)


def score(rows,i):
    a=rows[i]
    if a.get('v200') is None or a['ms'] is None:
        return None
    # Causal prediction from older brake events. Evaluate only when the held
    # action and conditions actually continue for the entire horizon.
    for j in range(i+1,len(rows)):
        b,c=rows[j-1],rows[j]
        if not continuous(b,c) or c['reason'] not in ('braking','stabilizing'):
            return None
        if any(c[k]!=a[k] for k in ('gear','lap','compound','absMode','tcMode','valid')):
            return None
        if any(row[k] is None for row in (a,b,c) for k in ('brake','brakeCmd','grip','v')):
            return None
        if any(abs(c[k]-a[k])>.035 for k in ('brake','brakeCmd')) or abs(c['grip']-a['grip'])>.01:
            return None
        if c['ms']>=a['ms']+200:
            u=(a['ms']+200-b['ms'])/(c['ms']-b['ms'])
            return b['v']+u*(c['v']-b['v'])
    return None


def check_channels(rows):
    """Check observable signs and rolling scale, never impute a missing channel."""
    scales={k:[] for k in ('FL','FR','RL','RR')}
    accel=[]
    for a,b in zip(rows,rows[1:]):
        if not continuous(a,b) or not a.get('v') or not b.get('v') or b['v']<10:
            continue
        if b.get('reason')=='braking' and b.get('longG') is not None:
            dv=b['v']-a['v']
            if abs(dv)>.01:
                accel.append(dv*b['longG']>0)
        if b.get('latG') is None or abs(b['latG'])>.12 or b.get('brake') is None or b['brake']>.02:
            continue
        for p,values in scales.items():
            omega,r,ratio=(b.get(p+'_'+k) for k in ('omega','radius','ratio'))
            if None not in (omega,r,ratio) and abs(ratio)<.025 and r>0:
                values.append(abs(omega)*r/b['v'])
    return dict(braking_sign_samples=len(accel),same_sign_fraction=mean(accel) if accel else None,
                rolling_scale={k:median(v) if v else None for k,v in scales.items()})


def summarize(block):
    rows=block['rows']
    complete=block['errors']==0 and block['end'] not in ('missing','interrupted','error','')
    deltas=[b['ms']-a['ms'] for a,b in zip(rows,rows[1:]) if continuous(a,b)]
    errors=[]
    actions=[]
    for i,a in enumerate(rows):
        a['actual200']=score(rows,i) if complete else None
        if a['actual200'] is not None:
            errors.append(abs(a['actual200']-a['v200'])*3.6)
        if i==0 or not continuous(rows[i-1],a):
            continue
        p=rows[i-1]
        if any(row[k] is None for row in (p,a) for k in ('gasCmd','brakeCmd')):
            continue
        for event,trigger in (
           ('lift',p['gasCmd']>=.95>a['gasCmd']),
           ('brake',p['brakeCmd']<=.05<a['brakeCmd']),
           ('release',p['brakeCmd']>=.05>a['brakeCmd']),
           ('power',p['gasCmd']<.95<=a['gasCmd'])):
            if trigger:
                actions.append(dict(event=event,**{k:a[k] for k in
                    ('seq','lap','s','v','target','feedback','feedforward','limit','reason','brake','brakeCmd')}))
    return dict(source=block['meta'],rows=len(rows),end=block['end'],integrity=complete,
                format_errors=block['errors'],breaks=max(0,len(rows)-1-len(deltas)),
                median_hz=round(1000/median(deltas),2) if deltas else None,
                channels=check_channels(rows),reasons=Counter(r['reason'] for r in rows),
                missing={k:sum(r.get(k) is None for r in rows) for k in block['fields']},
                predictions=sum(r.get('v200') is not None for r in rows),scored=len(errors),
                mae_kmh=round(sum(errors)/len(errors),5) if errors else None,actions=actions)


def export(path,output):
    output.mkdir(parents=True,exist_ok=False)
    result=[]
    with path.open(encoding='utf8',errors='replace') as f:
        for n,block in enumerate(sessions(f),1):
            info=summarize(block)
            result.append(info)
            with (output/f'trace-{n}.csv').open('x',newline='',encoding='utf8') as out:
                writer=csv.DictWriter(out,fieldnames=block['fields']+['actual200'])
                writer.writeheader()
                writer.writerows(block['rows'])
    (output/'summary.json').write_text(json.dumps(result,indent=2),encoding='utf8')
    return result


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('output',type=Path)
    p.add_argument('--log',type=Path,default=documents()/'logs/custom_shaders_patch.log')
    args=p.parse_args()
    results=export(args.log,args.output)
    if not results:
        raise SystemExit('No AD40 captures found')
    for r in results:
        print({k:v for k,v in r.items() if k not in ('actions','missing')})
