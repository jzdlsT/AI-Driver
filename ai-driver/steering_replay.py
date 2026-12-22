"""Fit a sensitivity scenario to the user's earlier Abarth telemetry, then run the Lua app.
This uses recorded steering feedback, not commands sent to the CSP input interface.
"""
import argparse
import csv
import math
import os
from pathlib import Path
from statistics import mean, median

from test_driver import ROOT, AC, execute, load_track

TRACKS = ('ks_vallelunga/club_circuit', 'magione', 'ks_silverstone/national')


def fit(path):
    with path.open(encoding='utf8', newline='') as f:
        data = [{k: float(row[k]) for k in ('seconds', 'speed', 'steer', 'x', 'z',
                  'heading', 'ai', 'live', 'out', 'gear')} for row in csv.DictReader(f)]
    bins = [[] for _ in range(8)]
    for i in range(10, len(data)-6):
        window = data[i-10:i+7]
        if any(r['out'] or r['ai'] or r['gear'] < 1 or r['live'] != 2 for r in window):
            continue
        a, b, c = window[4], window[10], window[16]
        dt = c['seconds']-a['seconds']
        v = b['speed']/3.6
        if not 0.14 < dt < 0.35 or not 5 <= b['speed'] < 120:
            continue
        dx, dz = c['x']-a['x'], c['z']-a['z']
        ds = math.hypot(dx, dz)
        if ds < .25 or abs(ds-v*dt) > v*dt*.25:
            continue
        angle = math.remainder(math.atan2(dz, dx)-b['heading']-math.pi/2, math.tau)
        curvature = math.remainder(c['heading']-a['heading'], math.tau)/ds
        # 50 Hz recording. Offset the steering window by four samples (about 80 ms).
        u = mean(r['steer'] for r in window[:13])
        if (abs(angle) > .2 or not .01 < abs(u) < .8 or abs(b['steer']) < .015
                or not .25 < abs(curvature)*v*v < 6.7):
            continue
        bins[int(b['speed']//15)].append((v, math.atan(2.30*curvature)/u))
    # Equal weight per speed band, so a single long corner cannot dominate the fit.
    points = []
    for band in bins:
        if len(band) < 25:
            continue
        v, gain = map(median, zip(*band))
        print(f'{len(band):4} overlapping samples at {3.6*v:5.1f} km/h: gain {gain:.4f}')
        if gain <= 0:
            raise ValueError('Unexpected steering convention')
        points.append((v*v, 1/gain))
    if len(points) < 4:
        raise ValueError('Need motion in at least four speed bands')
    x, y = map(mean, zip(*points))
    slope = sum((a-x)*(b-y) for a,b in points) / sum((a-x)**2 for a,b in points)
    intercept = y-slope*x
    if not 1 < intercept < 5 or not 0 < slope/intercept < .01:
        raise ValueError('Unsupported fit')
    return 1/intercept, slope/intercept


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('recording', type=Path, help='Abarth manual.csv, 50 Hz')
    parser.add_argument('--laps', type=int, choices=range(2,21), default=5)
    args = parser.parse_args()
    gain, decay = fit(args.recording)
    print(f'Model only: gain(v) = {gain:.6f} / (1 + {decay:.7f} v^2), v in m/s', flush=True)
    os.chdir(ROOT)
    (ROOT.parent/'build/ai').mkdir(parents=True, exist_ok=True)
    benchmark = (ROOT/'benchmark.lua').read_text(encoding='utf8')
    for track in TRACKS:
        slug = 'replay-'+track.replace('/', '-')
        settings = f"slug='{slug}'\nruns={args.laps}\ngain={gain}\ndecay={decay}\n"
        execute(settings + load_track(AC/'content/tracks'/track) + benchmark)
