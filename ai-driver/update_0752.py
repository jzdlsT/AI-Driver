"""Verify the local plugin before upgrading or restoring 0.7.5.1."""
import argparse
from package_app import game_path, FILES_0751, FILES_0754 as FILES
from update_030 import upgrade


def update(game, dry=False, rollback=False):
    return upgrade(game, dry, rollback, '0.7.5.1', '0.7.5.2', FILES_0751, FILES)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    try:
        update(game_path(), args.check, args.rollback)
    except (RuntimeError, ValueError, OSError) as error:
        raise SystemExit(str(error)) from error
