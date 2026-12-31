"""Verify the local plugin before upgrading or restoring 0.7.3."""
import argparse
from package_app import AC, FILES_073, FILES_074 as FILES
from update_030 import upgrade


def update(game, dry=False, rollback=False):
    return upgrade(game, dry, rollback, '0.7.3', '0.7.4', FILES_073, FILES)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    try:
        update(AC, args.check, args.rollback)
    except (RuntimeError, ValueError, OSError) as error:
        raise SystemExit(str(error)) from error
