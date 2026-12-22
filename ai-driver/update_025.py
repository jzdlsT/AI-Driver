"""Install the verified 0.2.5 release over 0.2.4, or reverse the same change."""
import argparse
from package_app import AC
from update_024 import upgrade


def update(game, dry=False, rollback=False):
    upgrade(game,dry,rollback,'0.2.4','0.2.5')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback',action='store_true')
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    update(AC,args.check,args.rollback)
