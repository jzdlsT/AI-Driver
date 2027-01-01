"""Offline tests with artificial track and session files only."""

import math
import os
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import check_setup as c
from test_driver import load_track


def points(xz):
    return struct.pack("<4i", 7, len(xz), 0, 0) + b"".join(
        struct.pack("<4fi", x, 0, z, 0, i) for i, (x, z) in enumerate(xz)
    )


class Preflight(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()

    def put(self, name, value):
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(value if isinstance(value, bytes) else value.encode("utf8"))
        return p

    def test_custom_game(self):
        self.put("目录/acs.exe", b"")
        with patch.dict(os.environ, AI_DRIVER_AC_PATH=str(self.root / "目录")):
            self.assertEqual(c.game_path(), self.root / "目录")

    def test_bad_path_does_not_fall_back(self):
        for path in ("relative", str(self.root / "missing"), r"\\host\share\game"):
            with patch.dict(os.environ, AI_DRIVER_AC_PATH=path), self.assertRaises(ValueError):
                c.game_path()

    def test_redirected_local_appdata(self):
        expected = self.root / "AppData/Local/AI-Driver/telemetry"
        expected.mkdir(parents=True)
        with patch.object(Path, 'home', return_value=self.root), patch.dict(
            os.environ, LOCALAPPDATA=str(self.root)
        ):
            self.assertEqual(c.archive_path(), expected)
            other = self.root / "AI-Driver/telemetry"
            other.mkdir(parents=True)
            self.assertEqual(c.archive_path(), other)

    def test_no_config(self):
        r = c.setup(self.root, self.root, self.root)
        self.assertTrue(any(x["state"] == c.STOP for x in r["checks"]))
        self.assertEqual(r['layouts'], [])
        self.assertEqual(list(self.root.iterdir()), [])

    def test_template_and_axes(self):
        for name, wear in [('cfg/assists.ini', 0), ('templates/custom.ini', 1)]:
            self.put(name, f'[ASSISTS]\nTYRE_WEAR={wear}\nTRACTION_CONTROL={wear}\n')
        self.put(
            'cfg/controls.ini',
            '[HEADER]\nINPUT_METHOD=WHEEL\n[CONTROLLERS]\nCON0=Base\n'
            + ''.join(f'[{name}]\nJOY=0\nAXLE=0\n' for name in c.SECTIONS),
        )

        def snapshot():
            return {p: p.read_bytes() for p in self.root.rglob('*') if p.is_file()}

        before = snapshot()
        checks = {x["title"]: x for x in c.setup(self.root, self.root, self.root)["checks"]}
        self.assertEqual(checks["无感接管配置"]["state"], c.WARN)
        self.assertEqual(checks["胎损倍率"]["state"], c.WARN)
        self.assertIn('TRACTION_CONTROL 0 / 1', checks["辅助差异"]["value"])
        self.assertEqual(snapshot(), before)

    def test_default_and_custom_layout(self):
        base = 'content/tracks/test/'
        self.put(base + 'ui/ui_track.json', '{}')
        self.put(base + 'ui/east/ui_track.json', '{"name":"East"}')
        data = points(
            [(100 * math.cos(i * math.tau / 50), 100 * math.sin(i * math.tau / 50)) for i in range(50)]
        )
        data += struct.pack('<i', 50) + (bytes(20) + struct.pack('<ff', 5, 5) + bytes(44)) * 50
        path = self.put(base + 'east/ai/fast_lane.ai', data)
        rows = c.tracks(self.root, 'TEST/East')
        self.assertEqual([r['key'] for r in rows], ['test/east', 'test'])
        self.assertEqual(rows[0]['lane'], '可解析')
        self.assertFalse(rows[0]['ok'])
        self.assertEqual(rows[1]['lane'], '缺失')
        folder = path.parent.parent
        self.assertIn('points={', load_track(folder))
        path.write_bytes(data[:-1])
        self.assertEqual(c.lane(folder), '未能解析')

    @unittest.skipUnless(c.LUA.is_file(), 'Pinned TeX Live unavailable')
    def test_real_decoder(self):
        a = self.put('a', points([(i * 4, 0) for i in range(10)]))
        b = self.put('b', points([(i * 30, 0) for i in range(10)]))
        d = self.put('d', b'')
        self.assertEqual(c.pits([a, b, d]), {a: '可解析', b: '解析失败', d: '解析失败'})

    def test_missing_decoder(self):
        a = self.put('a', b'')
        with patch.object(c, 'LUA', self.root / 'absent.exe'):
            self.assertEqual(c.pits([a])[a], '未验证')

    def test_interrupted_and_invalid_lap(self):
        self.put('a/session.txt', 'version=0.7.5\nmode=A')
        self.put('a/end.txt', 'reason=Enter cockpit')
        self.put('a/laps.csv', 'attempt,time_ms,valid\n1,60000,0\n2,80001,1\n')
        self.put('b/session.txt', 'version=0.7.5.1')
        self.put('b/laps.csv', 'attempt,time_ms,valid\n1,123')
        b, a = c.recent(self.root)
        self.assertEqual((a['done'], a['valid'], a['best']), ('2', '1', '1:20.001'))
        self.assertIn('旧版', a['status'])
        self.assertEqual((b['status'], b['valid']), ('未见结束记录', '—'))

    def test_escape_and_refresh(self):
        self.put('one/session.txt', 'car=</td><script>alert(1)</script>')
        data = c.setup(self.root, self.root, self.root)
        page = c.render(dict(data, runs=c.recent(self.root), timestamp='sample'))
        self.assertNotIn('<script>', page)
        self.assertIn('&lt;script&gt;', page)
        with patch.object(c, 'OUT', self.root):
            path = c.write_report('old')
            self.assertEqual(path, c.write_report(page))
            self.assertEqual(path.read_text(encoding='utf8'), page)


if __name__ == '__main__':
    unittest.main()
