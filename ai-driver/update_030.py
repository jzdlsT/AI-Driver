"""Offline 0.2.5 <-> 0.3.0 upgrade. Preserve CSP storage and unrelated files."""
import argparse
import os
import tempfile
from pathlib import Path
from uuid import uuid4
import psutil
from package_app import AC, REL
from update_022 import package_files


OLD=('manifest.ini','AIDriver.lua','driver.lua','experience.lua')
MODULES=('speed_plan.lua','racing_line.lua')
NEW=OLD+MODULES


def payload(folder,name):
    path=folder/name
    if path.is_symlink() or path.resolve()!=path.absolute():
        raise RuntimeError(f'Unexpected link: {path}')
    return path.read_bytes() if path.exists() else None


def update(game,dry=False,rollback=False):
    upgrade(game,dry,rollback,'0.2.5','0.3.0',OLD,NEW)


def upgrade(game,dry,rollback,previous,current,old_names,new_names):
    folder=game/REL
    if not (game/'acs.exe').is_file() or folder.resolve()!=folder.absolute():
        raise RuntimeError('Unexpected game directory')
    old={**dict.fromkeys(new_names),**package_files(previous,old_names)}
    new=package_files(current,new_names)
    # 0.4.3 has a separate profile namespace and supports decoding legacy
    # memories. Both source archives are verified by digest, storage is not
    # part of the payload. Other transitions still require identical readers.
    if old['experience.lua']!=new['experience.lua'] and (previous,current)!=('0.4.2','0.4.3'):
        raise RuntimeError('Unreviewed memory schema transition')
    source,target=(new,old) if rollback else (old,new)
    version=previous if rollback else current
    def snapshot():
        return {k:payload(folder,k) for k in new_names}
    existing=snapshot()
    if existing==target:
        print(f'AI-Driver {version} installed and verified.')
        return
    if existing!=source:
        raise RuntimeError('Unexpected or modified plugin files, no changes made')
    if dry:
        print('Source and target verified, no changes made.')
        return
    if any((p.info['name'] or '').lower() in ('acs.exe','acs_x86.exe')
           for p in psutil.process_iter(['name'])):
        raise RuntimeError('Exit the driving session first')
    probe=folder/('write-check-'+uuid4().hex+'.tmp')
    try:
        os.close(os.open(probe,os.O_CREAT|os.O_EXCL|os.O_WRONLY|os.O_TEMPORARY))
    except PermissionError as e:
        raise SystemExit(f'Write permission denied for {folder}. No changes made.') from e
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        staging=Path(tmp)
        changed=[]
        try:
            for key in reversed(new_names):
                if source[key]==target[key]:
                    continue
                dest=folder/key
                item=staging/key
                backup=staging/(key+'.backup')
                if source[key] is not None:
                    backup.write_bytes(source[key])
                if target[key] is not None:
                    item.write_bytes(target[key])
                if payload(folder,key)!=source[key]:
                    raise RuntimeError(f'Concurrent edit: {dest}')
                if target[key] is None:
                    dest.replace(item)
                elif source[key] is None:
                    item.rename(dest)  # Windows refuses a new-file collision.
                else:
                    item.replace(dest)
                changed.append(key)
            if snapshot()!=target:
                raise RuntimeError('Verification failed')
        except BaseException:
            for key in reversed(changed):
                if payload(folder,key)==target[key]:
                    if source[key] is None:
                        (folder/key).replace(staging/key)
                    else:
                        (staging/(key+'.backup')).replace(folder/key)
            raise
    print(f'AI-Driver {version} installed and verified.')
    return True


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    update(AC,args.check,args.rollback)
