"""Compare every actuator sample to the frozen 0.3.1 app, including observer failure."""
from pathlib import Path
from tempfile import TemporaryDirectory
import os
from test_driver import execute, load_track, ROOT, AC
from package_app import FILES_031, FILES_040
from update_022 import package_files


def run():
    scenario=load_track(AC/'content/tracks/ks_zandvoort')
    baseline=package_files('0.3.1',FILES_031)
    current=package_files('0.4.0',FILES_040)
    previous=Path.cwd()
    with TemporaryDirectory() as tmp:
        out=Path(tmp)/'build/ai'
        out.mkdir(parents=True)
        try:
            for mode,files in [('old',baseline),('enabled',current),('fail',current)]:
                work=Path(tmp)/mode
                (work/'AIDriver').mkdir(parents=True)
                for name,data in files.items():
                    (work/'AIDriver'/name).write_bytes(data)
                os.chdir(work)
                execute("slug='ks_zandvoort'\nruns=2\ngt=true\nmanual=true\ncaptured=0\n"
                        f"expected='{mode}'\nfailObserver=expected=='fail'\n"
                        "compareStream=assert(io.open('actuators.bin','wb'))\n"+scenario+
                        (ROOT/'benchmark.lua').read_text(encoding='utf8'))
                stream=(work/'actuators.bin').read_bytes()
                if mode=='old':
                    reference=stream
                else:
                    assert reference==stream and len(stream)>44000
                    print(mode,len(stream)//44,'identical actuator frames')
        finally:
            os.chdir(previous)


if __name__=='__main__':
    run()
