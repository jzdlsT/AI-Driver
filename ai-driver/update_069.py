"""Offline one-step update from 0.6.8 or 0.6.8.1. AC must be closed."""
import argparse
from package_app import AC, FILES_068, FILES_069 as FILES, REL
from update_030 import upgrade


def update(game, dry=False, rollback=False, rollback_to='0.6.8'):
    if rollback_to not in ('0.6.8', '0.6.8.1'):
        raise ValueError('Unknown rollback target')
    # Selection is only a hint. upgrade compares every byte with both
    # verified archives, including absence of the benchmark in 0.6.8.
    previous = rollback_to if rollback else (
        '0.6.8.1' if (game/REL/'benchmark.lua').exists() else '0.6.8')
    names = FILES_068 if previous == '0.6.8' else FILES
    return upgrade(game, dry, rollback, previous, '0.6.9', names, FILES)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true', help='Restore 0.6.8 by default')
    parser.add_argument('--rollback-to', choices=('0.6.8', '0.6.8.1'))
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    try:
        update(AC, args.check, args.rollback or bool(args.rollback_to), args.rollback_to or '0.6.8')
    except (RuntimeError, ValueError, OSError) as error:
        raise SystemExit(str(error)) from error
