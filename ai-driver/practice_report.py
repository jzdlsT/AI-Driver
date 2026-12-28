"""Read-only, post-session diagnosis. Never writes training data or driver settings."""
import argparse
import hashlib
import json
import re
from pathlib import Path
from statistics import mean
from live_report import act_reader, read_act


def load(folder, file):
    return json.loads((folder/file).read_text(encoding='utf-8-sig'))


def manual(folder):
    # Interrupted learning attempts and uncredited traversals are separate.
    data = load(folder, 'result.json')
    policy = load(folder, 'scope.json')
    episodes = load(folder, 'practice-sequence.json')
    path = folder/'session.act'
    if (len(data['players']) != 1 or policy['use_for_training'] is not False
            or episodes['use_for_training'] is not False
            or hashlib.sha256(path.read_bytes()).hexdigest() != policy['sha256']):
        raise ValueError('Expected a verified, diagnosis-only solo archive')
    channels = act_reader(path)
    progress, gas, brake = (channels(k) for k in ('SPLINE_POSITION', 'THROTTLE', 'BRAKE'))
    if len({len(progress), len(gas), len(brake)}) != 1:
        raise ValueError('Inconsistent channels')
    rows = []
    partial = 0
    for item in episodes['episodes']:
        if not item['complete']:
            partial += int(item['start'] is not None)
            continue
        a, b = (round(item[k]*20) for k in ('start', 'finish'))
        if not (0 < a < b < len(progress) and progress[a-1] > .95 and progress[a] < .05
                and progress[b-1] > .95 and progress[b] < .05):
            raise ValueError('Unverified crossing')
        if any(abs(progress[j]-progress[j-1]) > .05 for j in range(a+1, b)):
            raise ValueError('Discontinuous traversal')
        rows.append([(progress[j], gas[j], brake[j]) for j in range(a, b)])
    return (data['players'][0]['car'], data['track']), rows, partial


def driver(folder):
    log = (folder/'app.log').read_text(encoding='utf8', errors='replace')
    ids = re.findall(r'AIDriver \| Start (\S+) (\S+) length=', log)
    if len(ids) != 1:
        raise ValueError('One uninterrupted activation required')
    results = load(folder, 'result.json')
    laps = [dict(count=i, ms=row['time']) for i, row in enumerate(results, 1)
            if row['car'] == 0 and row['time'] > 0 and not row['cuts']]
    read_act(folder/'session.act', laps, allow_first=True)
    rows = [[(s, gas, brake) for s, _, _, _, gas, brake in lap['actual']] for lap in laps]
    return ids[0], rows, len(results)-len(laps)


def report(label, rows, start, end):
    if not rows or not 0 <= start < end <= 1:
        raise ValueError('Expected complete traversals and a valid progress interval')
    values = []
    for lap in rows:
        part = [(g, b) for s, g, b in lap if start <= s < end]
        if not part:
            raise ValueError('No observations in selected interval')
        values.append((len(part)/20, sum(g >= 98 for g, b in part)/20,
                       sum(b > 2 for g, b in part)/20))
    print(label, 'n=', len(rows), 'mean seconds (elapsed, full gas, braking)',
          *(round(mean(col), 3) for col in zip(*values)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ai', type=Path)
    parser.add_argument('--manual', type=Path)
    parser.add_argument('--start', type=float, default=0)
    parser.add_argument('--end', type=float, default=1)
    args = parser.parse_args()
    identity, laps, skipped = driver(args.ai)
    print(*identity, 'excluded result rows', skipped)
    report('AI recorded laps', laps, args.start, args.end)
    if args.manual:
        car_track, rows, partial = manual(args.manual)
        if car_track != identity:
            raise ValueError('Different vehicle or track')
        print('Partial manual attempts', partial, 'conditions and validity unmatched')
        report('Manual traversals only', rows, args.start, args.end)
