"""Create or verify the AI驾驶 app package. No overwrites in the game folder."""
import argparse
from hashlib import sha256
from pathlib import Path
import zipfile

HERE=Path(__file__).resolve().parent
FILES_031=('manifest.ini','AIDriver.lua','driver.lua','experience.lua','racing_line.lua','speed_plan.lua','pit_exit.lua','gearbox.lua')
FILES_040=FILES_031+('grip.lua','observer.lua')
FILES_040P1=FILES_040+('handover.lua','controls.lua')
FILES_041=FILES_040P1+('dynamics.lua','transfer.lua')
FILES_042=FILES_041+('pace_search.lua','corridor.lua')
FILES_043=FILES_042+('response.lua','dashboard.lua')
FILES_044=FILES_043+('panel.lua',)
FILES_045=FILES_044+('steering_response.lua','action_trace.lua')
FILES_050=FILES_045+('interval.lua','trial_zones.lua','trial_actions.lua','corner_response.lua','trials.lua')
FILES_051=FILES_050+('capability.lua','maneuver.lua','local_policy.lua','stint_log.lua')
FILES_052=FILES_051+('approach.lua',)
FILES_053=FILES_052+('exploration.lua',)
FILES_054=FILES_053
FILES_060=FILES_054+('exit_response.lua',)
FILES_061=FILES_060+('axle_response.lua','repeatability.lua')
FILES_061P1=FILES_061+('lap_clock.lua',)
FILES_062=FILES_061P1+('practice.lua',)
FILES_063=FILES_062+('pedal_search.lua',)
FILES_064=FILES_063+('line_search.lua',)
FILES_065=FILES_064+('lift_test.lua',)
FILES_066=FILES_065+('sectors.lua',)
FILES_067=FILES_066+('pedal_trace.lua',)
FILES_068=FILES_067+('course.lua','group_search.lua')
FILES_069=FILES_068+('benchmark.lua',)
FILES_0711=FILES_069+('axle_budget.lua','tyre_state.lua')
FILES_073=FILES_0711+('protocol.lua','telemetry.lua','wear_lab.lua')
FILES_074=FILES_073+('test_queue.lua',)
FILES_0751=FILES_074+('practice_memory.lua',)
FILES_0754=FILES_0751+('pitwall.lua',)
FILES_076=FILES_0754+('adaptive.lua','shadow.lua','shadow_weights.lua')
FILES=FILES_076+('residual.lua',)
AC=Path(r'D:\SteamLibrary\steamapps\common\assettocorsa')
REL=Path('apps/lua/AIDriver')
OUT=HERE.parent/'build/ai'
def game_path():
    """Use Steam's registered local installation. Do not guess between copies."""
    import os
    specified = os.environ.get('AI_DRIVER_AC_PATH')
    if specified:
        path = Path(specified)
        if not path.is_absolute() or str(path).startswith('\\\\') or not (path/'acs.exe').is_file():
            raise ValueError('Check AI_DRIVER_AC_PATH (absolute local AC folder required)')
        return path
    if os.name != 'nt':
        return AC
    import winreg
    locations = set()
    for view in (winreg.KEY_WOW64_32KEY, winreg.KEY_WOW64_64KEY):
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                    r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 244210',
                    0, winreg.KEY_READ | view) as key:
                path = Path(winreg.QueryValueEx(key, 'InstallLocation')[0])
            if path.is_absolute() and not str(path).startswith('\\\\') and (path/'acs.exe').is_file():
                locations.add(path)
        except OSError:
            continue
    if (AC/'acs.exe').is_file():
        locations.add(AC)
    if len(locations)>1:
        raise ValueError('Multiple AC folders. Set AI_DRIVER_AC_PATH to one local game folder.')
    return next(iter(locations), AC)


def panel_checks():
    # Packaged Lua checks these source files only on request, never during driving.
    return '\n'.join("  ['%s']='%s'," % (f,sha256((HERE/'AIDriver'/f).read_bytes()).hexdigest())
                     for f in FILES if f!='pitwall.lua')

def package():
    if panel_checks() not in (HERE/'AIDriver/pitwall.lua').read_text('utf8'):
        raise ValueError('Refresh the embedded file list before packaging')
    OUT.mkdir(exist_ok=True,parents=True)
    manifest=(HERE/'AIDriver/manifest.ini').read_text(encoding='utf-8')
    version=next(s.split('=',1)[1].strip() for s in manifest.splitlines() if s.startswith('VERSION ='))
    name=OUT/f'AIDriver-{version}.zip'
    # A published local archive can be the rollback source for an update.
    # Preserve its digest even if a Git checkout changed the source timestamps.
    if not name.exists():
        with zipfile.ZipFile(name,'x',zipfile.ZIP_DEFLATED) as z:
            for f in FILES:
                z.write(HERE/'AIDriver'/f,(REL/f).as_posix())
    with zipfile.ZipFile(name) as z:
        assert z.testzip() is None
        assert sorted(z.namelist())==sorted((REL/f).as_posix() for f in FILES)
        for f in FILES:
            if z.read((REL/f).as_posix())!=(HERE/'AIDriver'/f).read_bytes():
                raise RuntimeError(f'Existing {name} differs. Bump VERSION before packaging.')
    print(name,sha256(name.read_bytes()).hexdigest())
    return name
def check(folder):
    for f in FILES:
        if (folder/f).read_bytes()!=(HERE/'AIDriver'/f).read_bytes():
            raise RuntimeError(f'Different file: {folder/f}')
    print('Verified all',len(FILES),'files:',folder)
def install(game):
    folder=game/REL
    if not (game/'acs.exe').is_file() or not (game/'extension/internal/lua-sdk/ac_apps/lib.lua').is_file():
        raise RuntimeError('AC or CSP Lua SDK unavailable')
    if folder.exists():
        check(folder)
        return
    data={f:(HERE/'AIDriver'/f).read_bytes() for f in FILES}
    folder.mkdir(exist_ok=False)
    for f,content in data.items():
        with (folder/f).open('xb') as file:
            file.write(content)
    check(folder)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['package','install','verify'],default='package',nargs='?')
    action=parser.parse_args().action
    if action=='package':
        package()
    elif action=='install':
        install(AC)
    else:
        check(AC/REL)
