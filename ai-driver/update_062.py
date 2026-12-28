"""Upgrade the verified 0.6.1 or 0.6.1p1 plugin. Never modify AC driving settings."""
import argparse
from package_app import AC, REL, FILES_061, FILES_061P1, FILES_062 as FILES
from update_030 import upgrade


def update(game,dry=False,rollback=False):
    # Rollback always selects the last simulator-tested release.
    manifest=game/REL/'manifest.ini'
    if not rollback and manifest.is_file() and b'VERSION = 0.6.1p1' in manifest.read_bytes():
        return upgrade(game,dry,False,'0.6.1p1','0.6.2',FILES_061P1,FILES)
    return upgrade(game,dry,rollback,'0.6.1','0.6.2',FILES_061,FILES)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    try:
        update(AC,args.check,args.rollback)
    except (RuntimeError,ValueError,OSError) as error:
        raise SystemExit(str(error)) from error
