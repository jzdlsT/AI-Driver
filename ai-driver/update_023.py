"""Local driver upgrade. Refuse unknown payloads, preserve the verified 0.2.2 fallback."""
import argparse
from pathlib import Path
import sys
import psutil
from package_app import AC, REL, HERE, FILES, check
import update_022 as base


def switch_driver(game, dry=False, rollback=False):
    dest=game/REL
    if not (game/'acs.exe').is_file() or dest.resolve()!=dest.absolute():
        raise RuntimeError('Unexpected game directory')
    old=base.package_files('0.2.2')
    new={f:(HERE/'AIDriver'/f).read_bytes() for f in FILES}
    core={f:new[f] for f in base.FILES}
    extra=dest/'experience.lua'
    payload=new[extra.name]
    if extra.is_symlink() or (extra.exists() and extra.read_bytes()!=payload):
        raise RuntimeError('Local experience module differs, update stopped')
    first,last=(core,old) if rollback else (old,core)
    base.switch(dest,first,last,True)
    if dry:
        return
    if any((p.info['name'] or '').lower() in ('acs.exe','acs_x86.exe')
           for p in psutil.process_iter(['name'])):
        raise RuntimeError('Exit the driving session first')
    created=False
    if not rollback and not extra.exists():
        with extra.open('xb') as f:
            f.write(payload)
        created=True
    try:
        base.switch(dest,first,last)
    except BaseException:
        if created and extra.read_bytes()==payload and all((dest/k).read_bytes()==v for k,v in old.items()):
            extra.unlink()
        raise
    if rollback:
        if extra.exists() and extra.read_bytes()==payload:
            extra.unlink()
    else:
        check(dest)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    switch_driver(AC,args.check,args.rollback)
    if not args.rollback and not args.check:
        sys.path.insert(0,str(HERE.parent/'probes'))
        from install_probe import install
        install(AC)
        print('AI-Driver 0.2.3 and DriverSense 0.1.1 installed and verified.')
