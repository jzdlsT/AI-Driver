"""Exercise create/write/read/auto-delete in the two plugin folders; never touch plugin files."""
import argparse
import os
from uuid import uuid4
from install_probe import AC


def verify(path):
    if not path.is_dir():
        return 'missing directory'
    if path.is_symlink() or path.is_junction() or path.resolve()!=path:
        return 'unexpected redirect'
    try:
        probe=path/('driver-access-'+uuid4().hex+'.tmp')
        def ephemeral(name,flags):
            return os.open(name,flags | os.O_TEMPORARY)
        with open(probe,'x+b',opener=ephemeral) as f:
            f.write(b'AI-Driver')
            f.flush()
            f.seek(0)
            if f.read()!=b'AI-Driver':
                return 'readback failed'
        return 'ok'
    except OSError as e:
        return f'{type(e).__name__} ({e.errno})'


if __name__=='__main__':
    argparse.ArgumentParser(description=__doc__).parse_args()
    results={name:verify(AC/'apps/lua'/name) for name in ('AIDriver','DriverSense')}
    for k,v in results.items():
        print(k,v)
    raise SystemExit(0 if set(results.values())=={'ok'} else 1)
