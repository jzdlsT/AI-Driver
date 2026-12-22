"""Read only DriverSense metrics. Do not infer minimization from focus."""
import argparse
from pathlib import Path
import json
import statistics as st
import math


def stats(xs):
    if not xs:
        return None
    x=sorted(xs)
    return dict(n=len(x),median=round(st.median(x),3),p95=round(x[math.ceil(.95*len(x))-1],3),max=round(x[-1],3))


def unpack(raw):
    values=raw.split(',')
    if len(values)!=16:
        raise ValueError('partial group')
    def distribution(i):
        n=int(values[i])
        if not n:
            return None
        bound=int(values[i+1])
        return dict(n=n,p95_upper_ms=bound if bound<=1000 else None,
                    max=float(values[i+2]))
    group=dict(ticks=int(values[0]),span_s=float(values[1]),ffb_samples=int(values[2]),
               ffb_span=None if values[3]=='-' else float(values[3]),
               shots=int(values[4]),repeat=int(values[5]),cross=int(values[6]),
               tick_ms=distribution(7),image_gap_ms=distribution(10),callback_ms=distribution(13))
    if (group['callback_ms'] or {}).get('n',0)!=group['shots']:
        raise ValueError('shot count mismatch')
    return group


def analyze(lines):
    runs=[]
    segment=None
    run=None
    for line in lines:
        if 'DriverSense ' not in line:
            continue
        parts=line.partition('DriverSense ')[2].split()
        if not parts:
            continue
        kind=parts[0]
        d=dict(x.split('=',1) for x in parts[1:] if '=' in x)
        if kind=='start':
            run={'start':float(d['t']),'stop':'incomplete','segments':[]}
            runs.append(run)
            segment=None
        if run is None:
            continue
        if kind in ('progress','stop') and 'base' in d:
            try:
                run['groups']={k:unpack(d[k]) for k in ('base','fg','bg')}
                run['snapshot']=kind
            except (ValueError,KeyError):
                run['snapshot']='malformed'
        if kind=='stop':
            run['stop']=d.get('reason','unknown')
            run['elapsed_s']=round(float(d['t'])-run['start'],6)
            run=None
        elif kind=='tick':
            now=float(d['t'])
            phase=('baseline' if now-run['start']<3 else 'capture',d['bg'])
            if not segment or segment['phase']!=phase:
                segment=dict(phase=phase,begin=now,end=now,ffb=[],ticks=[],shots=[],latency=[],repeat=0,last=None)
                run['segments'].append(segment)
            else:
                segment['ticks'].append((now-segment['end'])*1000)
            segment['end']=now
            if d['ffb']!='NA':
                segment['ffb'].append(float(d['ffb']))
        elif kind=='shot' and segment and d['cross']=='0' and float(d['sent'])>=segment['begin']:
            done=float(d['t'])
            segment['shots'].append(done)
            segment['latency'].append(1000*(done-float(d['sent'])))
            segment['repeat']+=int(d['sig']==segment['last'])
            segment['last']=d['sig']
    for run in runs:
        for seg in run['segments']:
            times=seg.pop('shots')
            f=seg.pop('ffb')
            seg.pop('last')
            seg.update(tick_ms=stats(seg.pop('ticks')),callback_ms=stats(seg.pop('latency')),
                       image_gap_ms=stats([1000*(b-a) for a,b in zip(times,times[1:])]),
                       ffb_samples=len(f),ffb_span=round(max(f)-min(f),6) if f else None)
        if 'groups' in run:
            run['image_samples']=sum(g['shots'] for g in run['groups'].values())
        else:
            run['image_samples']=sum(s['callback_ms']['n'] for s in run['segments'] if s['callback_ms'])
        run['has_complete_image_log']=bool(run['image_samples'] and run['stop']=='complete'
                                           and run.get('snapshot','stop')=='stop')
        if not run['image_samples']:
            run['warning']='No image measurements in log. Elapsed time alone is insufficient.'
    return runs


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log',type=Path)
    with parser.parse_args().log.open(encoding='utf-8-sig',errors='replace') as stream:
        print(json.dumps(analyze(stream),indent=2))
