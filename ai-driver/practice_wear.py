"""Set only AC tyre wear for subsequent offline practice; restore original rates."""
import argparse
import json
import re
from pathlib import Path

import psutil
from check_laps import documents
from update_030 import payload
from update_031 import replace

FILES = ('cfg/assists.ini', 'templates/custom.ini')
RATE = re.compile(rb'(?mi)^([ \t]*TYRE_WEAR[ \t]*=[ \t]*)([0-3])(?=[ \t]*(?:;[^\n]*)?\r?$)')
BACKUP = Path(__file__).resolve().parents[1] / 'build/ai/practice-wear.json'


def rate(raw):
    if not raw or raw.count(b'[') != 1 or not raw.lstrip(b'\xef\xbb\xbf \r\n\t').startswith(b'[ASSISTS]'):
        raise ValueError('Unexpected assists format')
    values = RATE.findall(raw)
    if len(values) != 1 or len(re.findall(rb'(?mi)^[ \t]*TYRE_WEAR[ \t]*=', raw)) != 1:
        raise ValueError('Missing, duplicate or unsupported TYRE_WEAR')
    return int(values[0][1])


def configure(root, backup, action):
    paths = [root / f for f in FILES]
    before = [payload(p.parent, p.name) for p in paths]
    rates = [rate(data) for data in before]
    if action == 'check':
        return rates
    if action not in ('off', 'restore'):
        raise ValueError('Unknown action')
    if not backup.exists():
        if action == 'restore':
            raise ValueError('No saved tyre wear rates to restore')
        if rates == [0, 0]:
            return rates
        backup.parent.mkdir(parents=True, exist_ok=True)
        with backup.open('x', encoding='ascii') as f:
            json.dump(rates, f)
    saved = json.loads(backup.read_text(encoding='ascii'))
    if (not isinstance(saved, list) or len(saved) != len(paths)
            or any(type(n) is not int or n not in range(4) for n in saved)):
        raise ValueError('Bad tyre wear backup')
    if any(r not in (0, old) for r, old in zip(rates, saved)):
        raise ValueError('Tyre wear changed outside this tool. Keeping your settings.')
    wanted = saved if action == 'restore' else [0, 0]
    done = []
    try:
        for path, raw, value in zip(paths, before, wanted):
            new = RATE.sub(lambda m: m[1] + str(value).encode('ascii'), raw)
            if raw != new:
                replace(path, raw, new)
                done.append((path, raw, new))
        for path, raw, value in zip(paths, before, wanted):
            if path.read_bytes() != RATE.sub(lambda m: m[1]+str(value).encode('ascii'), raw):
                raise RuntimeError('Configuration verification failed')
    except BaseException:
        for path, raw, new in reversed(done):
            replace(path, new, raw)
        raise
    if action == 'restore':
        backup.unlink()
    return wanted


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['off', 'restore', 'check'])
    action = parser.parse_args().action
    if action != 'check':
        names = {'acs.exe', 'acs_x86.exe', 'assettocorsa.exe', 'content manager.exe', 'contentmanager.exe'}
        if any((p.info['name'] or '').lower() in names for p in psutil.process_iter(['name'])):
            raise RuntimeError('Finish driving and close AC and the launcher first.')
    current, custom = configure(documents(), BACKUP, action)
    print(f'Verified TYRE_WEAR: active={current}, custom={custom}. 0 = off.')


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, ValueError, OSError) as exc:
        raise SystemExit(str(exc)) from exc
