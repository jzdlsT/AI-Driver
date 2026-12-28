"""Export only verified single-player laps and sampled CSP values, no driver identities."""
from pathlib import Path
import csv
import json
import re
import argparse
import struct
import math
from check_laps import documents, read_session


def clock(ms):
    return f'{ms//60000}:{ms//1000%60:02}.{ms%1000:03}'


def traces(lines, audit):
    points, laps = [], []
    records = iter(audit['crossings'])
    for line in lines:
        if 'AIDriver | ' not in line:
            continue
        msg = line.split('AIDriver | ', 1)[1].strip()
        data = dict(re.findall(r'(\w+)=(\S+)', msg))
        if msg.startswith('RUN '):
            points.append([float(data[k]) for k in ('s','kmh','target','steer','wheel','err','gear','out')]
                          + [float(x) for k in ('gas','brake') for x in data[k].split('/')])
        else:
            if msg.startswith('CROSS '):
                row = next(records)
                if row['reason'] is None:
                    assert row['samples'] == len(points) and row['count'] == int(data['count'])
                    laps.append(dict(count=row['count'],time=clock(row['ms']),ms=row['ms'],background=row['background'],
                        error=float(data['maxError']),lat=float(data['latG']),
                        peak=max(p[1] for p in points),covered=row['covered'],p=points))
            points = []
    assert len(laps) == audit['matched']
    return laps


def act_reader(path):
    """Return a checked channel reader without making any lap-validity claim."""
    raw = path.read_bytes()
    def channel(name, hz=20):
        offset = raw.index(name.encode('ascii')+b'\0')
        rate,n = struct.unpack_from('<II',raw,offset+36)
        if rate != hz or not 0 < n <= (len(raw)-offset-1068)//4:
            raise ValueError('Unexpected ACT channel header: '+name)
        data = struct.unpack_from(f'<{n}f',raw,offset+1068)
        if not all(map(math.isfinite,data)):
            raise ValueError('Invalid ACT samples')
        return data
    return channel


def read_act(path, laps, *, allow_first=False):
    """Read the local AC 1.16.4 x64 ACT layout, rejecting ambiguous lap boundaries."""
    channel = act_reader(path)
    beacon = channel('LAP_BEACON',100)
    edges = [i/100 for i in range(1,len(beacon)) if beacon[i] != beacon[i-1]]
    channels = [channel(k) for k in ('SPLINE_POSITION','SPEED','STEERANGLE','GEAR','THROTTLE','BRAKE')]
    progress = channels[0]
    wraps = [i for i in range(1,len(progress)) if progress[i-1]>.95 and progress[i]<.05]
    if len({len(c) for c in channels})!=1:
        raise ValueError('Inconsistent ACT timing channels')
    # Outlaps and cut laps can wrap the spline without a timing beacon.
    # Match both ends of each credited lap, never shift by ordinal wrap count.
    starts = []
    for t in edges:
        candidates = [i for i in wraps if abs(i/20-t)<=.15]
        if len(candidates)!=1:
            raise ValueError('Start line and beacon disagree')
        starts.append(candidates[0])
    for lap in laps:
        n = lap['count']
        if allow_first and n==1 and starts:
            last=starts[0]
            possible=[i for i in wraps if i<last and abs((last-i)/20-lap['ms']/1000)<=.055]
            if len(possible)!=1:
                raise ValueError('No unique first lap start')
            first=possible[0]
            lap['start_source']='spline+duration'
        else:
            if n<2 or n>len(edges) or abs(edges[n-1]-edges[n-2]-lap['ms']/1000)>.02:
                raise ValueError('ACT time does not match AC result')
            first,last=starts[n-2],starts[n-1]
        if last<=first or any(abs(progress[i]-progress[i-1])>.05 for i in range(first+1,last)):
            raise ValueError('Unexpected jump inside a credited lap')
        rows = []
        for i in range(first,last):
            s,v,wheel,gear,gas,brake = [c[i] for c in channels]
            rows.append([round(s,6),round(v*3.6,2),round(wheel,2),int(gear),round(gas,2),round(brake,2)])
        lap['actual'] = rows
        lap['peak'] = max(p[1] for p in rows)


def export(folder, output, act=None):
    audit = read_session(folder)
    if not audit['matched']:
        raise ValueError('No verified AC lap, leaving previous reports intact')
    src = folder / 'logs/custom_shaders_patch.log'
    logs = [s for s in src.read_text(encoding='utf8', errors='replace').splitlines()
            if any(tag in s for tag in ('AIDriver | ', 'AIDriver assists', 'AIDriver focus=', 'AIDriver recovery=', 'AIDriver shift='))]
    valid = [s for s in (folder/'logs/log.txt').read_text(encoding='utf8', errors='replace').splitlines()
             if 'LAP VALID:' in s]
    laps = traces(logs, audit)
    if act:
        read_act(act, laps)
    output.mkdir(parents=True, exist_ok=True)
    if act:
        with (output/'AC-20Hz.csv').open('w',encoding='utf8',newline='') as f:
            w = csv.writer(f)
            w.writerow('lap,sample,progress,kmh,wheel_deg,gear,gas_percent,brake_percent'.split(','))
            for lap in laps:
                w.writerows([lap['count'],i,*p] for i,p in enumerate(lap['actual']))
    (output/'AIDriver.log').write_text('\n'.join(logs)+'\n',encoding='utf8')
    (output/'lap_valid.log').write_text('\n'.join(valid)+'\n',encoding='utf8')
    (output/'audit.json').write_text(json.dumps(audit,indent=2,ensure_ascii=False),encoding='utf8')
    with (output/'telemetry.csv').open('w', encoding='utf8',newline='') as f:
        w = csv.writer(f)
        w.writerow('lap,lap_ms,progress,kmh,target_kmh,steer,wheel_deg,error_m,gear,out,gas,gas_actual,brake,brake_actual'.split(','))
        for lap in laps:
            w.writerows([lap['count'],lap['ms'],*point] for point in lap['p'])
    template = (Path(__file__).parent/'live_template.html').read_text(encoding='utf8')
    first = next(r for r in audit['crossings'] if r['reason'] is None)
    car = {'abarth500':'Abarth 500 EsseEsse'}.get(first['car'], first['car'])
    track = {'ks_vallelunga-club_circuit':'Vallelunga Club'}.get(first['track'],first['track'])
    title = json.dumps(car+'　·　'+track).replace('<',r'\u003c')
    template = template.replace("'/*SESSION*/'",title)
    (output/'AI-Driving.html').write_text(template.replace('/*DATA*/',json.dumps(laps,allow_nan=False)),encoding='utf8')
    print(output, 'Matched', len(laps), 'Best', clock(audit['best_ms']))


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('output', type=Path)
    p.add_argument('--folder', type=Path)
    p.add_argument('--act', type=Path, help='Optional AC 1.16.4 x64 telemetry_dump.act from this session')
    args = p.parse_args()
    export(args.folder or documents(), args.output, args.act)
