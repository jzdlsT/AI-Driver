"""Switch only between the two verified local releases. Run with AC closed."""
import argparse
from hashlib import sha256
import io
from pathlib import Path
import subprocess
import tempfile
import zipfile

from package_app import AC, OUT, REL

FILES=('manifest.ini','AIDriver.lua','driver.lua')


RELEASES = {
    '0.7.7': 'bc89679ec550b384bda5e84a7bbf6ac3a54cb823dd2e8bc5d8ae6686d05f9251',
    '0.7.6.1': '22782d7c0d0fdf865d2af7d79a7e1a310ef0e3ffbb37cfaf9ee1a3e07c9911fe',
    '0.7.6': '04334bfd013a17a0148fa26acc596deec48039d6a84e0342312123007e87b347',
    '0.7.5.4': '8ac37b9a53b9a2d0ae5480d91ed061223519f0df2baede9c0e5ac0b64e24ccbe',
    '0.7.5.3': '34e48e8572caf272a70ccff081366f8fed0a04cf6abecec33e85b9e6d955ffd6',
    '0.7.5.2': 'b8dc10110c0a959503c1f048b65c83aed5cf0ae71b5703a06a31eb215dd9a114',
    '0.7.5.1': '4499d2dfb0fd0019750e32c530c1eae885bcdf758b97759dfeb2c0063095311a',
    '0.7.5': 'bb7e5a92cb4ea4c7125370cbd447382ad3606d6763b0cbb1b277bd993554b292',
    '0.7.4.2': '78ed876d5fe9238f137c3164a6c1b36cf5e602654746e05a36b51d0806da3ed1',
    '0.7.4.1': '2457b61d67613266e37bb4446aae780a6c792816364bb1ec62e789f821102f55',
    '0.7.4': 'e0e7529c2313cbff33cd376b8bc84c533136cc423aad4a06a83513fda22cccec',
    '0.7.3': '5e080011abed3b81b6313a0b493de6903face105fc9e5ad6919476a351862ec6',
    '0.7.2': '75dad4f328ea73f8e4e79a6ce56f751270456b5ea5c81cc780e6e6ed0b7235e7',
    '0.7.1.1': 'aefc057682af38cdd076b5aeaea6b358c0b6fb48ca6fa3b1abb384e40476a3aa',
    '0.7.1': '2d9e177284242cf12dd022fe59efeb7be44dc2289343d424aeeec11eb12d7907',
    '0.7.0': '638ff85347d68cb9739e2e1659f41b68f8ab78aa2f4e669c603f34df610fdf70',
    '0.6.9.1': 'bea0c2c5cdaf4d122ccfdc65488421463864883ee3adc7291a3fe2ef7e488597',
    '0.6.9': 'f0642fb4ae34f5a027bbe05ea25c4a6e4a3da774ca365652a0c49a3bb4535c76',
    '0.6.8.1': '1d95164adb9c3776f4e987455ddac5c854735f4f3d6528e56c7ba9b9ca3a39e6',
    '0.6.8': 'a5588bde9b1fbd9b7434c7700c1ea24c7851ce4324d068cb6a6137f420826714',
    '0.6.7': 'ba7b24d11b8f311658d612cb7dd1fde5a6088c2614cf27e0f3c0d4796293ca9f',
    '0.6.6': '59168b51b6a7c3024ac755f7e66ae63af11c5f664a479dcc6f21602ee4a2e4e0',
    '0.6.5': '646b4437a33d915fb9a60349272fdb9fd058b3f8ee1b0dd4fd1500b927b65e27',
    '0.6.4': 'c54d02c99dd20542aa103f1098a8f4a2734ada5f85f697c6d95e58386b96659c',
    '0.6.3': '55240a6bdbc860f1a07b189846e244604bc11bd398b0fedf4c144cfcd67644b9',
    '0.6.2': '2e99b850e554fc53be98f71375119e67eb999bb6e811f9f075a9e5a0b6aa6882',
    '0.6.1p1': '452cd4a3759c5bfa878932b594fba1c0e009ad6c8e6eac6fd271aeb105f350ce',
    '0.6.1': '35fea224bbb76d0fd2171168ac1b0710fba4abce8ae1f5ce2a7576c6eac18fe6',
    '0.6.0': 'e840cfd301372f5a7b35cffc15709f91acb7b78ebc8955d34b087eee45433b39',
    '0.5.4': '194a8b770c518cdebb7592081999f36ac199a7f70073319a2fde5de267b37fa4',
    '0.5.3': '713a5cb82c2b347273ebcd4259f0af1e8f97c045eb272fa95332a7c7c260bd17',
    '0.5.2': '547b88d2bc23b9e052ccd8f9280376f07bd6d9836a5a19b63d5366a87f2afc43',
    '0.5.1': '3328fce8f470032806707ddde12cb10d36cc03e684ce2e757882e60bdd822e1d',
    '0.5.0': 'b400db55865026411223b1bf19679b2c9cd0675998d96f0aef2e8abb59de556d',
    '0.4.5': '51870c1e87b03b2d224ad388bf358b8661bc2b5ba7557a46e411af3a12516e13',
    '0.4.4': 'cb49959e3be677d6fe7b06fb89773ef6c019e342a762cb2d2f88e50b0b9643c3',
    '0.4.3': '2f69747da3e0520be9f7d8789e48e0d673f83ca9e23020281ecc88e569182951',
    '0.4.2': '8ef2116515603af470660f56b6e62c385da8f912a879d7cb7a30a3c91cd3c3fb',
    '0.4.1': '12ab463a550347a33f6b6468ecba0980f7a248e52b0ca10dbe3475fc055d6536',
    '0.4.0-p1': 'b1cad6d5160541e0d0fa56b8e3985f7dc6cb001400c89cf4b0682598286bd6a8',
    '0.4.0': 'b6d9a33b0e134fa5fc8934ece7b3dd859ab0e3f3dc12d8b20220124edc5759f2',
    '0.3.1': '9e545f98db3975d6bf03b989716948b9084c18d1c6e0cc0c988f80cd62b2e3b3',
    '0.3.0': '48b7318b11d09bcc3ba37bba7ff97aaef5e76895c465179ebe67fff49eb7909b',
    '0.2.5': '6fe56c6891f4f844172982a86627ce892c6374d1071e754c6d13eaf36af03f04',
    '0.2.4': 'f5d13bae6f00502cc549ae7f7e56e5ace7335740a9bcd1ff2f04b47a61d5be8b',
    '0.2.1': '885726db2f70673fc32625f503b7ade8640dacd9424c8b81075514943133d8e5',
    '0.2.2': 'b19139de49f7bb4bbc306e0c2c6b3ff38d90b806551d9bc19954d94ec7f2e57f',
    '0.2.3': '0e7e0b553a7354c66ebf3f837a511119085b78090b59ce6a410751417a355347',
}


def package_files(version, names=FILES):
    path = OUT / f'AIDriver-{version}.zip'
    data = path.read_bytes()
    if sha256(data).hexdigest() != RELEASES[version]:
        raise ValueError(f'Unexpected archive: {path}')
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        return {name: z.read((REL/name).as_posix()) for name in names}


def require_closed():
    result = subprocess.check_output(['tasklist.exe', '/FO', 'CSV', '/NH'])
    if any(line.lower().startswith((b'"acs.exe",', b'"acs_x86.exe",'))
           for line in result.splitlines()):
        raise RuntimeError('Close the AC driving session first.')


def switch(folder, old, new, dry_run=False):
    if folder.is_symlink() or any((folder/name).is_symlink() for name in FILES):
        raise RuntimeError('Unexpected link in app directory')
    current = {name: (folder/name).read_bytes() for name in FILES}
    if current == new:
        print('Already installed and verified.')
        return
    if current != old:
        raise RuntimeError('Unknown or locally modified installation. No changes made.')
    if dry_run:
        print('Verified existing app and both archives. No changes made.')
        return
    with tempfile.TemporaryDirectory(dir=folder) as staging:
        changed = []
        for name in FILES:
            (Path(staging)/name).write_bytes(new[name])
            (Path(staging)/(name+'.original')).write_bytes(old[name])
        try:
            for name in ('driver.lua', 'AIDriver.lua', 'manifest.ini'):
                dest = folder/name
                if dest.read_bytes() != old[name]:
                    raise RuntimeError(f'Concurrent change: {dest}')
                (Path(staging)/name).replace(dest)
                changed.append(name)
            if any((folder/name).read_bytes() != new[name] for name in FILES):
                raise RuntimeError('Verification failed')
        except BaseException:
            for name in reversed(changed):
                dest = folder/name
                if dest.read_bytes() == new[name]:
                    (Path(staging)/(name+'.original')).replace(dest)
            raise
    print('Installed and verified all three files.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', action='store_true')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    src, dst = ('0.2.2', '0.2.1') if args.rollback else ('0.2.1', '0.2.2')
    print(f'AI Driver {src} -> {dst}')
    if not args.check:
        require_closed()
    switch(AC/REL, package_files(src), package_files(dst), args.check)
