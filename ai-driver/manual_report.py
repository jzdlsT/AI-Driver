"""Export user-confirmed solo reference data separately from AI training."""
import argparse
import csv
import json
from pathlib import Path
from live_report import read_act


def export(folder, output):
    data=json.loads((folder/'out/race_out.json').read_text(encoding='utf-8-sig'))
    log=(folder/'logs/custom_shaders_patch.log').read_text(encoding='utf8',errors='replace')
    if any(tag in log for tag in ('AIDriver | Start ', 'AIDriver | RUN ', 'AIDriver | CROSS ')):
        raise ValueError('AI or mixed session, not a manual reference')
    if len(data['players'])!=1 or len(data['sessions'])!=1 or data['sessions'][0]['type'] not in (1,4):
        raise ValueError('Expected one offline solo practice or hotlap session')
    results=data['sessions'][0]['laps']
    laps=[dict(count=i,ms=r['time']) for i,r in enumerate(results,1) if r['car']==0 and r['time']>0]
    if not laps or len(laps)!=len(results):
        raise ValueError('Ambiguous results')
    read_act(folder/'aim/telemetry_dump.act',laps,allow_first=True)
    output.parent.mkdir(parents=True,exist_ok=True)
    with output.open('x',encoding='utf8',newline='') as f:
        writer=csv.writer(f)
        writer.writerow('source track car tyre cuts lap ms start sample_s progress kmh steering_deg gear throttle_pct brake_pct'.split())
        for lap,r in zip(laps,results):
            info=['manual_reference',data['track'],data['players'][0]['car'],r['tyre'],r['cuts'],
                  lap['count'],lap['ms'],lap.get('start_source','beacons')]
            for i,row in enumerate(lap['actual']):
                writer.writerow(info+[i/20]+row)
            print(lap['count'],lap['ms'],len(lap['actual']),lap['peak'],info[-1])
    return laps


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('evidence',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--confirmed-manual',action='store_true',required=True)
    args=parser.parse_args()
    export(args.evidence,args.output)
