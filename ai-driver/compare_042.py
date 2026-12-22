"""Frozen 0.4.1 versus working controller. Identical route, state and grip."""
import argparse
import os
from compare_041 import modules, ROOT, AC, execute, load_track, OUT, FILES_041

if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick',action='store_true')
    args=parser.parse_args()
    os.chdir(ROOT)
    OUT.mkdir(exist_ok=True,parents=True)
    source="drivers={} compare042=true quick="+str(args.quick).lower()+"\n"
    source+=modules('0.4.1',FILES_041)
    source+=load_track(AC/'content/tracks/ks_zandvoort')
    execute(source+(ROOT/'compare_041.lua').read_text(encoding='utf8'))
