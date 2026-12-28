"""Read-only audit of AI驾驶 log segments against AC's single-player result.
No key events or device access. Run after leaving the session, before the next launch.
"""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
import re


def documents():
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER,
                        r'Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders') as key:
        return Path(winreg.QueryValueEx(key, 'Personal')[0]) / 'Assetto Corsa'


def inspect_log(lines):
    """A release or a new activation always breaks continuity, even within one session."""
    result = dict(ready=False, starts=0, crossings=[], last_event=None)
    start = prev = None
    background = entire = recovery = False
    rows = []
    for line in lines:
        if 'AIDriver focus=' in line:
            background = line.rstrip().endswith('focus=false')
            entire = entire and background
        if 'AIDriver recovery=' in line:
            recovery = True
        if 'AIDriver | ' not in line:
            continue
        msg = line.split('AIDriver | ', 1)[1].strip()
        result['last_event'] = msg
        m = re.match(r'Start (\S+) (.+) length=([\d.]+) lap=(\d+)', msg)
        if m:
            car, track, length, initial = m.groups()
            start = (car, track, float(length), int(initial))
            prev, rows = None, []
            background = entire = recovery = False
            result['starts'] += 1
            continue
        if msg.startswith('Ready '):
            result['ready'] = True
        if not start:
            continue
        data = dict(re.findall(r'(\w+)=(\S+)', msg))
        try:
            if msg.startswith('TIMING_START ') and prev is None and start[3] == 0 and int(data['count']) == 0:
                prev, rows = 0, []
                entire, recovery = background, False
                continue
            if msg.startswith('RUN '):
                entire = entire and data.get('bg') == '1'
                recovery |= data.get('mode', 'Drive') != 'Drive'
                rows.append((float(data['t']), float(data['m']), float(data['kmh']),
                             float(data['gas'].split('/')[1]), int(data['out'])))
                continue
            if msg.startswith('CROSS '):
                car, track, length, initial = start
                count, ms = int(data['count']), int(data['ACms'])
                covered = float(data['covered'])
                reason = None
                if prev is None:
                    reason = 'first crossing after activation'
                elif count != prev + 1 or count <= initial:
                    reason = 'lap counter gap'
                elif recovery:
                    reason = 'recovery during lap'
                elif data['valid'] != 'true' or ms <= 0:
                    reason = 'invalid or missing AC time'
                elif not 400 < length < 30000 or not .975 <= covered / length < 1.025:
                    reason = 'incomplete distance'
                elif (len(rows) < 2 or not all(all(map(math.isfinite, r)) for r in rows)
                      or any(not 0 < b[0]-a[0] <= 1.3 for a,b in zip(rows, rows[1:]))
                      or not ms/1000-2.7 <= rows[-1][0]-rows[0][0] <= ms/1000+.25):
                    reason = 'timing mismatch or incomplete samples'
                elif (max(r[3] for r in rows) <= .05 or all(r[4]==4 for r in rows)
                      or any(not 0 <= r[4] <= 4 for r in rows)
                      or not length-.1*length <= rows[-1][1]-rows[0][1] <= length*1.025):
                    reason = 'insufficient driving evidence'
                result['crossings'].append(dict(car=car, track=track, count=count,
                    ms=ms, covered=covered, samples=len(rows), reason=reason,
                    background=bool(rows and entire), recovery=recovery))
                entire, recovery = background, False
                prev, rows = count, []
                continue
        except (KeyError, ValueError, IndexError):
            result['last_event'] = 'malformed or incomplete event'
        start, prev, rows = None, None, []
    return result


def corroborate(audit, ac_lines):
    """Invalid attempts can repeat the previous completed COUNT without advancing it."""
    flags = {}
    for line in ac_lines:
        m = re.search(r'LAP VALID:\s*(\d+)\s+CUTS:\s*(\d+),\s*COUNT:\s*(\d+)', line)
        if m:
            ok, cuts, number = map(int, m.groups())
            flags.setdefault(number, []).append((ok,cuts))
    for row in audit['crossings']:
        history = flags.get(row['count'], [])
        clean = history[:1]==[(1,0)] and all(ok==0 and cuts>0 for ok,cuts in history[1:])
        row['ac_clean'] = clean
        if clean and len(history)>1:
            row['subsequent_cut_attempts'] = len(history)-1
        if not row['reason'] and not row['ac_clean']:
            row['reason'] = 'AC log did not confirm a unique clean lap'


def match_results(audit, race, fresh):
    players = race.get('players', [])
    sessions = race.get('sessions', [])
    eligible = (fresh and len(players) == 1 and len(sessions) == 1
                and sessions[0].get('type') in (1, 4))
    times = Counter()
    numbered = {}
    if eligible:
        for lap in sessions[0].get('laps', []):
            if (lap.get('car') == 0 and lap.get('cuts', 0) == 0
                    and lap.get('valid', True) and isinstance(lap.get('time'), int)):
                times[lap['time']] += 1
                if isinstance(lap.get('lap'),int):
                    numbered[lap['lap']+1] = lap
    accepted = []
    for row in audit['crossings']:
        if row['reason']:
            continue
        ms = row['ms']
        base = race.get('track', '')
        layout = race.get('trackConfiguration', '') or race.get('track_config', '')
        tracks = {base + '-' + layout} if layout else {base}
        if not eligible:
            row['reason'] = 'no fresh single-player AC result'
        elif (row['car'] != players[0].get('car') or not base
              or (row['track'] not in tracks and not (
                  not layout and row['track'].startswith(base+'-')))):
            row['reason'] = 'car or track mismatch'
        elif times[ms] < 1 or (numbered and numbered.get(row['count'],{}).get('time') != ms):
            row['reason'] = 'no corresponding clean AC lap'
        elif row.get('subsequent_cut_attempts') and not numbered.get(row['count'],{}).get('sectors'):
            row['reason'] = 'repeated counter requires numbered AC sectors'
        elif numbered and numbered[row['count']].get('sectors') and sum(numbered[row['count']]['sectors']) != ms:
            row['reason'] = 'sector times disagree'
        else:
            times[ms] -= 1
            if numbered:
                row['sectors_ms'] = numbered[row['count']].get('sectors',[])
            accepted.append(ms)
    audit['matched'] = len(accepted)
    audit['background_matched'] = sum(r['background'] and not r['reason'] for r in audit['crossings'])
    audit['best_ms'] = min(accepted, default=None)
    return audit


def read_session(folder):
    log = folder / 'logs/custom_shaders_patch.log'
    out = folder / 'out/race_out.json'
    with log.open(encoding='utf-8-sig', errors='replace') as src:
        audit = inspect_log(src)
    with (folder / 'logs/log.txt').open(encoding='utf-8-sig', errors='replace') as src:
        corroborate(audit, src)
    try:
        race = json.loads(out.read_text(encoding='utf-8-sig'))
        fresh = abs(out.stat().st_mtime-log.stat().st_mtime) <= 60
    except (FileNotFoundError, json.JSONDecodeError):
        race, fresh = {}, False
    return match_results(audit, race, fresh)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--folder', type=Path, help='Assetto Corsa folder containing logs/ and out/')
    args = parser.parse_args()
    result = read_session(args.folder or documents())
    print(json.dumps(result, ensure_ascii=False, indent=2))
    raise SystemExit(0 if result['matched'] else 1)
