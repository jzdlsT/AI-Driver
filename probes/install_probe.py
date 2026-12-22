"""Install DriverSense, or upgrade only the exact known 0.1.0 files."""
from pathlib import Path
from hashlib import sha256
from tempfile import NamedTemporaryFile
import psutil
import sys

SOURCE = Path(__file__).resolve().parent / 'DriverSense'
AC = Path(r'D:\SteamLibrary\steamapps\common\assettocorsa')
FILES = ('DriverSense.lua', 'manifest.ini')
ORIGINAL = {
    'DriverSense.lua': 'e9ce1d6cbc838f636c0f13033972afe397251e05620e2e45a0eb7faa726e37d7',
    'manifest.ini': '591293d6aaeca79e09d3e84c2a0a3b14f68b06b25f2e7cef48fe9d5c7dfee4b3',
}


def replace_file(path, expected, new):
    with NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        staged=Path(tmp.name)
        tmp.write(new)
    try:
        if path.is_symlink() or path.read_bytes()!=expected:
            raise RuntimeError('File changed during upgrade')
        staged.replace(path)
    finally:
        staged.unlink(missing_ok=True)


def install(game, check=False):
    if not (game/'acs.exe').is_file() or not (game/'extension/internal/lua-sdk/ac_apps/lib.lua').is_file():
        raise RuntimeError('AC and CSP required')
    target = game/'apps/lua/DriverSense'
    data = {name:(SOURCE/name).read_bytes() for name in FILES}
    if target.is_symlink() or target.is_junction() or target.resolve()!=target.absolute():
        raise RuntimeError('Unexpected link')
    empty=not target.exists() or not any(target.iterdir())
    old={}
    if not empty:
        for name in FILES:
            path=target/name
            if path.is_symlink() or not path.is_file():
                raise RuntimeError('Unexpected or incomplete probe. No files overwritten.')
            old[name]=path.read_bytes()
            if old[name]!=data[name] and sha256(old[name]).hexdigest()!=ORIGINAL[name]:
                raise RuntimeError('Unknown local edits. No files overwritten.')
    if old!=data:
        if check:
            print('Probe not installed' if empty else 'Known older probe. Update required.')
            return False
        if any((p.info['name'] or '').lower() in ('acs.exe','acs_x86.exe')
               for p in psutil.process_iter(['name'])):
            raise RuntimeError('Exit the AC driving session first')
        target.mkdir(exist_ok=True)
        for name, contents in data.items():
            if empty:
                with (target/name).open('xb') as file:
                    file.write(contents)
            elif old[name]!=contents:
                replace_file(target/name,old[name],contents)
    if any((target/n).read_bytes()!=b for n,b in data.items()):
        raise RuntimeError('Different probe present. No files overwritten.')
    print('DriverSense 0.1.1 installed and verified.')
    return True


if __name__ == '__main__':
    if sys.argv[1:] not in ([],['--check']):
        raise SystemExit('Expected no arguments or --check')
    sys.exit(0 if install(AC,'--check' in sys.argv) else 1)
