"""Export only user-selected ACT intervals for local diagnostic Lua replay."""
import argparse
from pathlib import Path
from live_report import act_reader


def export(act, dest, first, last, lock):
    read = act_reader(act)
    s, v, g, t, b, w = [read(k) for k in
                        ('SPLINE_POSITION', 'SPEED', 'GEAR', 'THROTTLE', 'BRAKE', 'STEERANGLE')]
    wraps = [i for i in range(1, len(s)) if s[i - 1] > .95 and s[i] < .05]
    if not (0 < first <= last < len(wraps) and lock > 0 and
            all(len(a) == len(s) for a in (v, g, t, b, w))):
        raise ValueError('Check lap range, ACT channels and steering lock')
    with dest.open('x', encoding='ascii') as stream:
        for lap in range(first, last + 1):
            for i in range(wraps[lap - 1], wraps[lap]):
                stream.write(f'{lap} {i/20:.2f} {v[i]*3.6:.2f} {g[i]:.0f} '
                             f'{t[i]/100:.3f} {b[i]/100:.3f} {w[i]/lock:.5f}\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('act', type=Path)
    parser.add_argument('dest', type=Path)
    parser.add_argument('first', type=int)
    parser.add_argument('last', type=int)
    parser.add_argument('lock', type=float, help='Degrees from centre to one steering stop')
    args = parser.parse_args()
    export(args.act, args.dest, args.first, args.last, args.lock)
