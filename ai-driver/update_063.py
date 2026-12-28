"""Upgrade a verified 0.6.2 installation or roll back to it. AC must be closed."""
import argparse
from package_app import AC, FILES_062, FILES_063 as FILES
from update_030 import upgrade


def update(game,dry=False,rollback=False):
    return upgrade(game,dry,rollback,'0.6.2','0.6.3',FILES_062,FILES)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    try:
        update(AC,args.check,args.rollback)
    except (RuntimeError,ValueError,OSError) as error:
        raise SystemExit(str(error)) from error
