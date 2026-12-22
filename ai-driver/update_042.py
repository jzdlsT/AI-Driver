"""Upgrade only the verified 0.4.1 plugin. Never modify AC driving settings."""
import argparse
from package_app import AC, FILES_041, FILES_042 as FILES
from update_030 import upgrade


def update(game,dry=False,rollback=False):
    return upgrade(game,dry,rollback,'0.4.1','0.4.2',FILES_041,FILES)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    try:
        update(AC,args.check,args.rollback)
    except (RuntimeError,ValueError,OSError) as error:
        raise SystemExit(str(error)) from error
