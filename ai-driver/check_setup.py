"""Read-only AC preflight. No controller access, game startup or configuration writes."""

import argparse
import configparser
import csv
from datetime import datetime
import html
import json
import math
import os
from pathlib import Path
from string import Template
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

from check_laps import documents
from live_report import clock
from package_app import FILES, HERE, OUT, REL, game_path
from practice_wear import BACKUP, configure
from test_driver import read_track
from update_022 import package_files

LUA = Path(r'C:\texlive\2025\bin\windows\texlua.exe')
OK, WARN, STOP, NOTE = '通过', '留意', '需处理', '记录'
SECTIONS = ('STEER', 'THROTTLE', 'BRAKES')


def read(path, limit=524288):
    try:
        with path.open('rb') as f:
            raw = f.read(limit + 1)
        if len(raw) > limit:
            return ''
        try:
            return raw.decode('utf-8-sig')
        except UnicodeDecodeError:
            return raw.decode('gb18030', errors='replace')
    except OSError:
        return ''


def ini(path):
    cfg = configparser.ConfigParser(interpolation=None, strict=False, inline_comment_prefixes=(';',))
    try:
        cfg.read_string(read(path))
        return cfg
    except configparser.Error:
        return {}


def pairs(path, sep='='):
    return dict(line.split(sep, 1) for line in read(path).splitlines() if sep in line)


def local(root, path):
    try:
        return path.resolve().is_relative_to(root.resolve())
    except (OSError, RuntimeError):
        return False


def archive_path():
    # Some launchers redirect LOCALAPPDATA for child processes only.
    suffix = Path('AI-Driver/telemetry')
    home = Path.home() / 'AppData/Local' / suffix
    path = Path(os.environ.get('LOCALAPPDATA') or home.parent.parent) / suffix
    return path if path.is_dir() or not home.is_dir() else home


def pits(paths):
    # Avoid retaining every mod's binary data in memory at once.
    result = {}
    for i in range(0, len(paths), 48):
        result.update(decode_batch(paths[i : i + 48]))
    return result


def decode_batch(paths):
    """Run exactly the plugin decoder. Only the point portion is consumed."""
    results, jobs = {}, {}
    for path in paths:
        try:
            with path.open('rb') as f:
                data = f.read(16 + 24000 * 20)
            if not LUA.is_file():
                results[path] = '未验证'
            else:
                jobs[path] = data.hex()
        except OSError:
            results[path] = '缺失或不可读'
    if not jobs:
        return results
    try:
        proc = subprocess.run(
            [str(LUA), '--safer', '--nosocket', 'check_routes.lua'],
            cwd=HERE,
            input=('\n'.join(jobs.values()) + '\n').encode('ascii'),
            timeout=15,
            capture_output=True,
            check=True,
        )
        lines = proc.stdout.decode('ascii').splitlines()
        if len(lines) != len(jobs) or not all(s.isdecimal() for s in lines):
            raise ValueError('Unexpected decoder output')
        for path, n in zip(jobs, lines):
            results[path] = '可解析' if int(n) > 0 else '解析失败'
    except (OSError, subprocess.SubprocessError, ValueError):
        results.update(dict.fromkeys(jobs, '未验证'))
    return results


def lane(folder):
    path = folder / 'ai/fast_lane.ai'
    try:
        if not path.is_file():
            return '缺失'
        if path.stat().st_size > 16 * 1024 * 1024:
            return '未验证'
        _, sides, dist = read_track(folder)
        if not 400 < dist[-1] < 30000 or not math.isfinite(dist[-1]):
            return '长度异常'
        if any(not (0 < a < 100 and 0 < b < 100) for a, b in sides):
            return '宽度待核'
        return '可解析'
    except (OSError, ValueError, struct.error, OverflowError):
        return '未能解析'


def tracks(game, selected):
    base = game / 'content/tracks'
    rows = []
    for pattern in ('*/ui/ui_track.json', '*/ui/*/ui_track.json'):
        for meta in base.glob(pattern):
            rel = meta.relative_to(base).parts
            folder = base / rel[0]
            if len(rel) == 4:
                folder = folder / rel[2]
            if (
                not local(base, meta)
                or not local(base, folder / 'ai/fast_lane.ai')
                or not local(base, folder / 'ai/pit_lane.ai')
            ):
                continue
            key = folder.relative_to(base).as_posix()
            try:
                info = json.loads(read(meta), strict=False)
                name = str(info.get('name') or key) if isinstance(info, dict) else key
            except (ValueError, RecursionError):
                name = key
            rows.append(
                dict(key=key, name=name, active=key.casefold() == selected.casefold(), lane=lane(folder))
            )
    results = pits([base / r['key'] / 'ai/pit_lane.ai' for r in rows])
    for r in rows:
        r['pit'] = results[base / r['key'] / 'ai/pit_lane.ai']
        r['ok'] = r['pit'] == r['lane'] == '可解析'
    return sorted(rows, key=lambda r: (not r['active'], r['ok'], r['name'].casefold()))


def setup(game, docs, archive, scan=tracks):
    checks = []

    def add(state, title, value):
        checks.append(dict(state=state, title=title, value=value))

    manifest = ini(game / REL / 'manifest.ini')
    version = manifest['ABOUT'].get('VERSION', '?') if 'ABOUT' in manifest else '?'
    current = ini(HERE / 'AIDriver/manifest.ini')['ABOUT']['VERSION']
    if not (game / 'acs.exe').is_file():
        add(STOP, '游戏目录', '找不到 acs.exe，检查 Steam 安装目录或 AI_DRIVER_AC_PATH。')
    if version != current:
        add(STOP, '插件版本', f'游戏 {version}，项目 {current}。退出场次后核对 01 更新。')
    else:
        try:
            expected = package_files(current, FILES)
            diff = [
                f
                for f in FILES
                if not (game / REL / f).is_file()
                or (game / REL / f).stat().st_size != len(expected[f])
                or (game / REL / f).read_bytes() != expected[f]
            ]
            add(
                STOP if diff else OK,
                '插件校验',
                f'{version} · '
                + ('缺失或不同 ' + ', '.join(diff) if diff else f'{len(FILES)} 个文件与发行包一致'),
            )
        except (OSError, ValueError, zipfile.BadZipFile, KeyError, RuntimeError):
            add(WARN, '插件校验', f'{version} · 版本号相符，无法核对本地发行包或文件。')
    csp = ini(game / 'extension/config/data_manifest.ini')
    build = csp['VERSION'].get('SHADERS_PATCH', '未知') if 'VERSION' in csp else '未知'
    sdk = read(game / 'extension/internal/lua-sdk/ac_apps/lib.lua', 8 * 1024 * 1024)
    missing = [
        k
        for k in ('overrideCarControls', 'getTrackAISplineSides', 'tryToStart')
        if 'ac.' + k + '(' not in sdk
    ]
    add(
        WARN if missing else OK,
        'CSP 接口声明',
        build
        + ' · '
        + (
            '未找到 ' + ', '.join(missing)
            if missing
            else '控制、赛道与发车接口已声明，运行状态以游戏为准。'
        ),
    )
    cfg = docs / 'cfg'
    race = ini(cfg / 'race.ini')

    def val(section, key):
        return race[section].get(key, '') if section in race else ''

    selected = '/'.join(filter(None, [val('RACE', 'TRACK'), val('RACE', 'CONFIG_TRACK')]))
    car = val('RACE', 'MODEL')
    settings = (
        val('RACE', 'CARS'),
        val('REMOTE', 'ACTIVE'),
        val('REPLAY', 'ACTIVE'),
        val('SESSION_0', 'TYPE'),
    )
    good = settings == ('1', '0', '0', '1')
    add(
        OK if good else WARN,
        '最近启动配置',
        '离线单车练习' if good else '请在启动器确认离线、单车、练习模式。',
    )
    layouts = scan(game, selected)
    row = next((r for r in layouts if r['active']), None)
    if row:
        add(
            OK if row['ok'] else WARN,
            '最近赛道',
            row['name'] + ' · 主线' + row['lane'] + '，维修区' + row['pit'],
        )
    else:
        add(WARN, '最近赛道', '没有找到匹配布局，请检查启动器选项。')
    controls = ini(cfg / 'controls.ini')
    wheel = 'HEADER' in controls and controls['HEADER'].get('INPUT_METHOD') == 'WHEEL'
    axes = []
    for key in SECTIONS:
        try:
            j, k = int(controls[key]['JOY']), int(controls[key]['AXLE'])
            name = controls['CONTROLLERS']['CON' + str(j)]
            if j >= 0 and 0 <= k <= 7 and name.strip():
                axes.append((j, k, name))
        except (ValueError, KeyError):
            pass
    bound = wheel and len(set(axes)) == 3
    add(
        OK if bound else WARN,
        '无感接管配置',
        (
            ' · '.join(dict.fromkeys(a[2] for a in axes))
            + '，方向 / 油门 / 刹车轴 '
            + ' / '.join(str(a[1]) for a in axes)
            if bound
            else '请确认方向盘模式和三个独立轴。仅影响无感接管，设备连接需进游戏确认。'
        ),
    )
    try:
        now, preset = configure(docs, BACKUP, 'check')
        add(
            OK if now == preset == 0 else WARN,
            '胎损倍率',
            f'当前 {now}，自定义模板 {preset}。'
            + ('' if now == preset == 0 else '做无胎损对照前先确认启动器选项。'),
        )
    except (ValueError, OSError, RuntimeError):
        add(WARN, '胎损倍率', '配置缺失或格式无法识别，需在游戏中核对。')
    assists = ini(cfg / 'assists.ini')
    template = ini(docs / 'templates/custom.ini')
    if 'ASSISTS' in assists and 'ASSISTS' in template:
        a, t = assists['ASSISTS'], template['ASSISTS']
        keys = ['AUTO_SHIFTER', 'STABILITY_CONTROL', 'IDEAL_LINE', 'TRACTION_CONTROL', 'ABS']
        changes = [
            k + ' ' + a.get(k, '?') + ' / ' + t.get(k, '?')
            for k in keys
            if k not in a or k not in t or a.get(k) != t.get(k)
        ]
        add(
            WARN if changes else OK,
            '辅助差异',
            (
                '当前 / 模板（? 表示未读到） · ' + ', '.join(changes)
                if changes
                else '换挡、稳定辅助、理想线、TC、ABS 配置一致。'
            ),
        )
    else:
        add(WARN, '辅助差异', '未读到完整的两份辅助配置。')
    try:
        free = shutil.disk_usage(next(p for p in (archive, *archive.parents) if p.is_dir())).free
        add(
            WARN if free < 1024**3 else NOTE,
            '遥测磁盘',
            f'剩余 {free/1024**3:.1f} GiB' + ('，低于 1 GiB 提醒线。' if free < 1024**3 else ''),
        )
    except (StopIteration, OSError):
        add(WARN, '遥测磁盘', '无法确认剩余空间。')
    return dict(checks=checks, layouts=layouts, version=version, car=car, track=selected)


def recent(archive, limit=5):
    try:
        dirs = sorted(
            (
                d
                for d in archive.iterdir()
                if d.is_dir() and local(archive, d) and (d / 'session.txt').is_file()
            ),
            key=lambda d: d.name,
            reverse=True,
        )
    except OSError:
        return []
    runs = []
    for d in dirs[:limit]:
        meta = pairs(d / 'session.txt')
        report = pairs(d / 'report.txt', '|')
        end = pairs(d / 'end.txt')
        reason = end.get('reason')
        times = []
        reader = csv.DictReader(read(d / 'laps.csv').splitlines())
        count = 0
        try:
            if not {'time_ms', 'valid'}.issubset(reader.fieldnames or ()):
                raise ValueError('Incomplete lap header')
            for lap in reader:
                if lap['valid'] not in ('1', '0'):
                    raise ValueError('Incomplete lap row')
                ms = int(lap['time_ms'])
                count += 1
                if lap['valid'] == '1' and ms > 0:
                    times.append(ms)
        except (csv.Error, TypeError, KeyError, ValueError):
            count = None
        status = '未见结束记录'
        if reason:
            status = {
                'Enter cockpit': '驾驶舱状态中断',
                'Parked in pits': '已回房',
                'Emergency manual': '紧急手动',
                'Session reset': '场次重置',
                'Closed': '应用关闭',
                'Car reset': '车辆重置',
            }.get(reason, '已结束')
        if reason == 'Enter cockpit' and meta.get('version') == '0.7.5':
            status += ' · 旧版暂停也会触发'
        runs.append(
            dict(
                mode=meta.get('mode', '—'),
                car=meta.get('car', '—'),
                track=meta.get('track', '—'),
                version=meta.get('version', '—'),
                status=status,
                queue=meta.get('queue', ''),
                done=report.get('计时尝试', str(count) if count is not None else '—'),
                valid=str(len(times)) if count is not None else '—',
                best=clock(min(times)) if times and count is not None else '—',
                date=d.name[:15],
                reason=reason or '',
            )
        )
    return runs


def render(model):
    def esc(s):
        return html.escape(str(s), quote=True)

    def tag(state):
        code = {OK: 'ok', WARN: 'warn', STOP: 'stop', NOTE: 'note'}[state]
        return f'<span class="{code}">{state}</span>'

    counts = {k: sum(x['state'] == k for x in model['checks']) for k in (STOP, WARN, OK)}
    state = STOP if counts[STOP] else WARN if counts[WARN] else OK
    checks = ''.join(
        f'<li>{tag(x["state"])}<b>{esc(x["title"])}</b><div>{esc(x["value"])}</div></li>'
        for x in sorted(model['checks'], key=lambda x: [STOP, WARN, OK, NOTE].index(x['state']))
    )
    layouts = model['layouts']
    routes = ''.join(
        '<tr class="'
        + ('pass' if r['ok'] else 'review')
        + '"><td>'
        + ('<em>最近</em> ' if r['active'] else '')
        + esc(r['name'])
        + '<small>'
        + esc(r['key'])
        + '</small></td><td>'
        + esc(r['lane'])
        + '</td><td>'
        + esc(r['pit'])
        + '</td></tr>'
        for r in layouts
    )
    runs = ''
    for r in model['runs']:
        runs += (
            '<tr><td>'
            + esc(r['mode'])
            + '<small>'
            + esc(r['version'])
            + '</small></td><td>'
            + esc(r['date'])
            + '<small>'
            + esc(r['car'])
            + ' · '
            + esc(r['track'])
            + '</small></td><td>'
            + esc(r['done'])
            + '<small>有效 '
            + esc(r['valid'])
            + '</small></td><td>'
            + esc(r['best'])
            + '</td><td>'
            + esc(r['status'])
            + '<small>'
            + esc(' · '.join(filter(None, (r['queue'], r['reason']))))
            + '</small></td></tr>'
        )
    if not runs:
        runs = '<tr><td colspan="5">未发现可读的本地遥测记录。</td></tr>'
    if not routes:
        routes = '<tr><td colspan="3">未找到赛道布局。</td></tr>'
    return Template((HERE / 'setup_template.html').read_text('utf8')).substitute(
        checks=checks,
        runs=runs,
        routes=routes,
        flag=tag(state),
        version=esc(model['version']),
        selected=esc(model['car'] or '—') + ' · ' + esc(model['track'] or '—'),
        timestamp=esc(model['timestamp']),
        total=len(layouts),
        passed=sum(r['ok'] for r in layouts),
        issues=counts[WARN] + counts[STOP],
        count=len(model['checks']),
    )


def write_report(page):
    OUT.mkdir(parents=True, exist_ok=True)
    target = OUT / 'preflight.html'
    temp = None
    try:
        with tempfile.NamedTemporaryFile(dir=OUT, mode='w', encoding='utf8', delete=False) as f:
            temp = Path(f.name)
            f.write(page)
        temp.replace(target)
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--open', action='store_true', help='Open local HTML without a server')
    args = parser.parse_args()
    archive = archive_path()
    data = setup(game_path(), documents(), archive)
    data.update(runs=recent(archive), timestamp=datetime.now().strftime('%Y-%m-%d %H:%M'))
    for item in data['checks']:
        print(item['state'], item['title'], item['value'])
    print('路线文件', sum(r['ok'] for r in data['layouts']), '/', len(data['layouts']))
    target = write_report(render(data))
    print(target)
    if args.open:
        os.startfile(str(target))
    return int(any(it['state'] == STOP for it in data['checks']))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError) as exc:
        print('检查未完成', exc, file=sys.stderr)
        sys.exit(2)
