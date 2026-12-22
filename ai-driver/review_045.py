"""Read the bounded 0.4.5 lift recorder after a stint. No controller imports."""
import argparse
from pathlib import Path
import re
from check_laps import documents

COLUMNS = ('time s kmh gear rpm gas actual_gas brake actual_brake steer error slip '
           'lateral preview reserve turn utilization raw_gas raw_brake limit filter shift').split()


def clips(text):
    # CSP stores each multi-line block under a numeric key in arbitrary order.
    results = []
    for record in re.finditer(r"(?m)^\d+='(lift session=\d+ [^']+)'", text):
        lines = record[1].splitlines()
        head = dict(re.findall(r'(\w+)=(\S+)', lines[0]))
        frames = []
        for line in lines[1:]:
            parts = line.split()
            if len(parts) != len(COLUMNS)+1 or parts[0] != 'F':
                raise ValueError('Malformed AD45 frame')
            frames.append(dict(zip(COLUMNS, parts[1:])))
        if frames:
            results.append((head, frames))
    return sorted(results, key=lambda item: int(item[0]['clip']))


def summarize(head, frames):
    near = [r for r in frames if float(r['time']) >= float(head['t'])]
    if not near:
        raise ValueError('No post-trigger frames')
    shifts = sorted({r['shift'] for r in frames if r['shift'] != '-'})
    return (f"session={head['session']} clip={head['clip']} lap={head['lap']} "
            f"s={head['s']} {head['kmh']}km/h G{head['gear']} "
            f"trigger={head['reason']}/{head['filter']} "
            f"minGas={min(float(r['gas']) for r in near):.2f} "
            f"minActual={min(float(r['actual_gas']) for r in near):.2f} "
            f"maxBrake={max(float(r['brake']) for r in near):.2f} "
            f"shiftTargets={','.join(shifts) or '-'} frames={len(frames)}")


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source',type=Path)
    parser.add_argument('--clip',type=int,help='Show individual frames of a single clip')
    args=parser.parse_args()
    source=args.source or documents()/'cfg/extension/state/lua/app/AIDriver.ini'
    found=clips(source.read_text(encoding='utf-8-sig',errors='replace'))
    if not found:
        print('No 0.4.5 clips found in the saved state.')
    for head,frames in found:
        if args.clip is not None and int(head['clip']) != args.clip:
            continue
        print(summarize(head,frames))
        if args.clip is not None:
            print(' '.join(COLUMNS))
            for frame in frames:
                print(' '.join(frame.values()))
