"""Read only AIDriver events. Never activate AC, even if telemetry stops."""
import argparse
import re
import time
from pathlib import Path
from check_laps import documents


def monitor(path, follow=False):
    offset, pending, previous = 0, b'', None
    while True:
        try:
            with path.open('rb') as f:
                if f.seek(0, 2) < offset:
                    offset, pending, previous = 0, b'', None
                f.seek(offset)
                rows = (pending + f.read()).split(b'\n')
                offset, pending = f.tell(), rows.pop()
        except FileNotFoundError:
            if not follow:
                raise
            rows = []
        for row in rows:
            if b'AIDriver ' not in row:
                continue
            line = row.split(b'AIDriver ',1)[1].decode('utf8','replace').strip()
            if line.startswith('| RUN '):
                previous = time.monotonic()
                d = dict(re.findall(r'(\w+)=(\S+)',line))
                if not all(k in d for k in ('t','s','kmh','out','err','bg','mode')):
                    print(line,flush=True)
                    continue
                mode = line.partition('mode=')[2]
                if 'limit' in d:
                    mode += (f"  {d['limit']} pace={d.get('pace','?')} cond={d.get('condition','?')}"
                             f"  gas={d.get('gas','?')} brake={d.get('brake','?')}"
                             f"  peaks={d.get('peakGas','?')}/{d.get('peakBrake','?')}")
                focus = 'BG' if d['bg']=='1' else 'FG'
                print(f"{focus} {d['t']:>7}s  {d['s']}  {d['kmh']:>5} km/h  "
                      f"{d['err']:>6} m  out={d['out']}  {mode}", flush=True)
            elif line.startswith(('| ', 'focus=', 'recovery=', 'assists ', 'shift=', 'probe ',
                                  'vehicle ', 'line ', 'limits ', 'edge ', 'incident ', 'verdict ',
                                  'memory ', 'brake start ', 'journal ', 'finishing ', 'return to pits ')):
                print(line, flush=True)
                if line.startswith('| ') and not line.startswith('| CROSS'):
                    previous = time.monotonic() if line.startswith('| Start ') else None
        if not follow:
            return
        if previous is not None and time.monotonic()-previous > 5:
            print('No RUN for 5 s. Check session, pause or rendering.', flush=True)
            previous = None
        time.sleep(.5)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--log', type=Path)
    p.add_argument('--follow', action='store_true')
    args = p.parse_args()
    try:
        monitor(args.log or documents()/'logs/custom_shaders_patch.log', args.follow)
    except KeyboardInterrupt:
        pass
