"""Paired pedal tests on one fixed line. Uses local track, emits metrics only."""
import os
import argparse
from test_driver import ROOT, AC, execute, load_track
from update_022 import package_files
from update_030 import NEW
from package_app import OUT, FILES_040P1, FILES_041


def modules(version, files):
    parts = ["do local loaded={} local factories={}",
             "local function require(name) if not loaded[name] then loaded[name]=factories[name]() end return loaded[name] end"]
    for name, data in package_files(version, files).items():
        if name in ('driver.lua','speed_plan.lua','racing_line.lua','dynamics.lua','transfer.lua'):
            parts.append("factories['./"+name[:-4]+"']=function()\n"+data.decode('utf8')+"\nend")
    return "\n".join(parts+["drivers['"+version+"']=require('./driver') end\n"])


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick',action='store_true')
    args=parser.parse_args()
    os.chdir(ROOT)
    OUT.mkdir(exist_ok=True,parents=True)
    source="drivers={}\nquick="+str(args.quick).lower()+"\n"
    source+=modules('0.3.0',NEW)+modules('0.4.0-p1',FILES_040P1)
    source+=modules('0.4.1',FILES_041)
    source+=load_track(AC/'content/tracks/ks_zandvoort')
    execute(source+(ROOT/'compare_041.lua').read_text(encoding='utf8'))
