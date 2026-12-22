"""Archive audited 0.2.2 hotlaps. Never export a replay or an action sequence."""
from pathlib import Path
import argparse
import csv
import configparser
import hashlib
import json
import re
from statistics import median
from check_laps import read_session


def archive(folder, drive, tyre):
    audit = read_session(folder)
    if audit != json.loads((drive/'audit.json').read_text(encoding='utf8')):
        raise ValueError('Report and session differ')
    logs = (folder/'logs/custom_shaders_patch.log').read_text(encoding='utf8')
    if 'AIDriver | Ready 0.2.2' not in logs:
        raise ValueError('Expected reference 0.2.2 log')
    accepted = {r['count']: r for r in audit['crossings'] if not r['reason']}
    if not accepted or len({(r['car'],r['track']) for r in accepted.values()}) != 1:
        raise ValueError('Need a single verified combination')
    pace, laps = None, []
    for line in logs.splitlines():
        if 'AIDriver recovery=' in line or 'AIDriver | Start ' in line:
            pace = None
        if 'AIDriver | CROSS ' not in line:
            continue
        d = dict(re.findall(r'(\w+)=(\S+)',line))
        i = int(d['count'])
        if i in accepted and pace is not None:
            if int(d['ACms']) != accepted[i]['ms']:
                raise ValueError('Timing mismatch')
            laps.append(dict(lap=i,ms=accepted[i]['ms'],pace_used=pace,
                             background=accepted[i]['background'],peak_error_m=float(d['maxError']),
                             peak_slip=float(d['slip'])))
        pace = float(d['pace'])
    if len(laps)<3 or len({r['lap'] for r in laps})!=len(laps):
        raise ValueError('Need three distinct verified laps at known pace')
    with (drive/'AC-20Hz.csv').open(encoding='utf8') as f:
        rows = list(csv.DictReader(f))
    # Give each lap equal weight even when a slower lap includes more samples.
    sections = []
    for k in range(12):
        speeds = []
        for lap in laps:
            values = [float(p['kmh']) for p in rows if int(p['lap'])==lap['lap']
                      and k <= 12*float(p['progress']) < k+1]
            if not values:
                raise ValueError('Missing section')
            speeds.append(min(values))
        sections.append(dict(section=k+1,median_min_kmh=round(median(speeds),2),
                             range_kmh=[min(speeds),max(speeds)]))
    car = next(iter(accepted.values()))
    config=configparser.ConfigParser(strict=False)
    config.read(folder/'cfg/race.ini',encoding='utf-8-sig')
    context=dict(ambient_c=config.getfloat('TEMPERATURE','AMBIENT'),
                 road_c=config.getfloat('TEMPERATURE','ROAD'),
                 starting_grip_percent=config.getfloat('DYNAMIC_TRACK','SESSION_START'),
                 weather=config.get('WEATHER','NAME'))
    return dict(schema=1,mode='offline-physics',source_version='0.2.2',
                conditions=context,section_statistic='min speed per lap, descriptive only',
                car=car['car'],layout=car['track'],tyre=tyre,
                laps=laps,sections=sections,
                evidence_sha256={str(p.relative_to(folder)).replace('\\','/'):hashlib.sha256(p.read_bytes()).hexdigest()
                                 for p in sorted(folder.rglob('*')) if p.is_file()})


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('session',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--tyre',required=True,help='From the offline session display')
    args=parser.parse_args()
    result=archive(args.session/'evidence',args.session/'drive',args.tyre)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    with args.output.open('x',encoding='utf8') as f:
        json.dump(result,f,indent=2,allow_nan=False)
        f.write('\n')
