"""Offline one-step update from 0.6.9 or 0.6.9.1. AC must be closed."""
import argparse
from package_app import AC, FILES_069, FILES_0711 as FILES, REL
from update_030 import upgrade


def update(game, dry=False, rollback=False, rollback_to='0.6.9'):
    if rollback_to not in ('0.6.9', '0.6.9.1'):
        raise ValueError('Unknown rollback target')
    # Selection is only a hint. upgrade compares every byte with both
    # verified archives, including both new modules.
    manifest = game/REL/'manifest.ini'
    previous = rollback_to if rollback else (
        '0.6.9.1' if manifest.is_file() and b'VERSION = 0.6.9.1' in manifest.read_bytes() else '0.6.9')
    return upgrade(game, dry, rollback, previous, '0.7.0', FILES_069, FILES)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true', help='Restore 0.6.9 by default')
    parser.add_argument('--rollback-to', choices=('0.6.9', '0.6.9.1'))
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    try:
        update(AC, args.check, args.rollback or bool(args.rollback_to), args.rollback_to or '0.6.9')
    except (RuntimeError, ValueError, OSError) as error:
        raise SystemExit(str(error)) from error
