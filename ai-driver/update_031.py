"""Local upgrade for 0.3.0 and AC's selected Custom driving assists."""
import argparse
import os
import re
from uuid import uuid4
import psutil
from package_app import AC, FILES_031 as FILES, OUT
from update_030 import NEW, upgrade, payload
from check_laps import documents

VALUES={'IDEAL_LINE':0,'AUTO_SHIFTER':0,'STABILITY_CONTROL':0,'ABS':1,'TRACTION_CONTROL':1}


def profile(raw):
    if not raw.lstrip(b'\xef\xbb\xbf \t\r\n').startswith(b'[ASSISTS]') or raw.count(b'[')!=1:
        raise ValueError('Unexpected assists file')
    for key,value in VALUES.items():
        pat=rb'(?m)^([ \t]*'+key.encode()+rb'[ \t]*=[ \t]*)\d+(?=[ \t]*(?:;[^\n]*)?\r?$)'
        raw,n=re.subn(pat,lambda m:m[1]+str(value).encode(),raw)
        if n!=1:
            raise ValueError('Expected one setting for '+key)
    return raw


def replace(path,old,new):
    temp=path.with_name(path.name+'.'+uuid4().hex+'.tmp')
    with temp.open('xb') as f:
        f.write(new)
    try:
        if payload(path.parent,path.name)!=old:
            raise RuntimeError('Concurrent edit: '+str(path))
        os.replace(temp,path)
    finally:
        temp.unlink(missing_ok=True)


def configure(doc,backup,rollback=False,dry=False):
    changes=[]
    for name in ('cfg/assists.ini','templates/custom.ini'):
        dest=doc/name
        before=payload(dest.parent,dest.name)
        if before is None:
            raise ValueError('Missing settings: '+str(dest))
        saved=backup/dest.name
        if rollback:
            if not saved.exists():
                continue
            after=saved.read_bytes()
            if before!=after and profile(after)!=before:
                raise ValueError('Settings edited since update, keeping them: '+str(dest))
        else:
            after=profile(before)
            if before!=after and saved.exists() and saved.read_bytes()!=before:
                raise ValueError('Existing backup differs: '+str(saved))
        if after!=before:
            changes.append((dest,before,after,saved))
    if dry:
        print('Settings checked, files to change:',len(changes))
        return
    done=[]
    try:
        for dest,before,after,saved in changes:
            if not rollback and not saved.exists():
                backup.mkdir(exist_ok=True,parents=True)
                with saved.open('xb') as f:
                    f.write(before)
            replace(dest,before,after)
            done.append((dest,before,after))
            if dest.read_bytes()!=after:
                raise RuntimeError('Settings verification failed')
    except BaseException:
        for path,old,new in reversed(done):
            replace(path,new,old)
        raise
    print('Assists restored.' if rollback else 'Verified manual, stability 0, line off, ABS/TC Factory.')


def update(game,doc,backup,dry=False,rollback=False):
    if not dry and any((p.info['name'] or '').lower() in
            ('acs.exe','acs_x86.exe','assettocorsa.exe','content manager.exe')
            for p in psutil.process_iter(['name'])):
        raise RuntimeError('Close AC and its launcher before updating')
    configure(doc,backup,rollback,True)
    switched=upgrade(game,dry,rollback,'0.3.0','0.3.1',NEW,FILES)
    if not dry:
        try:
            configure(doc,backup,rollback)
        except BaseException:
            if switched:
                upgrade(game,False,not rollback,'0.3.0','0.3.1',NEW,FILES)
            raise
        print('Rollback completed.' if rollback else 'AI-Driver 0.3.1 and practice settings installed and verified.')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--check',action='store_true')
    p.add_argument('--rollback',action='store_true')
    a=p.parse_args()
    try:
        update(AC,documents(),OUT/'backup-031',a.check,a.rollback)
    except (RuntimeError,ValueError,OSError) as exc:
        raise SystemExit(str(exc)) from exc
