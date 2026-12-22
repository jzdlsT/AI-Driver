"""Upgrade the three vehicle-control files only. Keep DriverSense and memory intact."""
import argparse
import os
from uuid import uuid4
import psutil
from package_app import AC, REL
from update_022 import FILES, package_files, switch


def upgrade(game, dry, rollback, previous, version):
    folder=game/REL
    if not (game/'acs.exe').is_file() or folder.resolve()!=folder.absolute():
        raise RuntimeError('Unexpected game path')
    extra=folder/'experience.lua'
    for release in (previous,version):
        if extra.is_symlink() or extra.read_bytes()!=package_files(release,[extra.name])[extra.name]:
            raise RuntimeError('Memory module differs, update stopped')
    old=package_files(previous)
    new=package_files(version)
    if not dry and any((p.info['name'] or '').lower() in ('acs.exe','acs_x86.exe')
                       for p in psutil.process_iter(['name'])):
        raise RuntimeError('Exit the AC driving session first')
    source,target=(new,old) if rollback else (old,new)
    if not dry and any((folder/k).read_bytes()!=v for k,v in target.items()):
        # On Windows tempfile can retry an unwritable parent as a name collision.
        probe=folder/('write-check-'+uuid4().hex+'.tmp')
        try:
            os.close(os.open(probe,os.O_CREAT|os.O_EXCL|os.O_WRONLY|os.O_TEMPORARY))
        except PermissionError as error:
            raise SystemExit(f'Write permission denied for {folder}. No changes made.') from error
    switch(folder,source,target,dry)
    if not dry and not rollback:
        print(f'AI-Driver {version} installed and verified.')


def update(game, dry=False, rollback=False):
    upgrade(game,dry,rollback,'0.2.3','0.2.4')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    update(AC,args.check,args.rollback)
