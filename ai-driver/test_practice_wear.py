import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import practice_wear as wear


class WearTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.files = [root/f for f in wear.FILES]
        self.backup = root/'backup.json'
        self.apply = lambda action: wear.configure(root, self.backup, action)
        for i, path in enumerate(self.files):
            path.parent.mkdir()
            path.write_bytes(b'\xef\xbb\xbf[ASSISTS]\r\nTYRE_WEAR = '+str(i+1).encode()+b' ; x\r\nABS=1\r\n')
        self.raw = [p.read_bytes() for p in self.files]

    def test_roundtrip_preserves_edits(self):
        self.assertEqual(self.apply('check'), [1, 2])
        self.assertEqual(self.apply('off'), [0, 0])
        self.assertEqual(self.apply('off'), [0, 0])
        with self.files[1].open('ab') as f:
            f.write(b'TYRE_BLANKETS=0\r\n')
        self.assertEqual(self.apply('restore'), [1, 2])
        self.assertEqual(self.files[0].read_bytes(), self.raw[0])
        self.assertEqual(self.files[1].read_bytes(), self.raw[1]+b'TYRE_BLANKETS=0\r\n')

    def test_rollback(self):
        old = wear.replace
        def fail(path, before, after):
            if path == self.files[1]:
                raise PermissionError()
            old(path, before, after)
        with patch.object(wear, 'replace', fail), self.assertRaises(PermissionError):
            self.apply('off')
        self.assertEqual([p.read_bytes() for p in self.files], self.raw)

    def test_refuse_invalid_or_changed_rate(self):
        self.files[1].write_bytes(self.raw[1]+b'TYRE_WEAR=0\r\n')
        with self.assertRaises(ValueError):
            self.apply('off')
        self.assertEqual(self.files[0].read_bytes(), self.raw[0])
        self.files[1].write_bytes(self.raw[1])
        self.apply('off')
        self.files[1].write_bytes(self.raw[1].replace(b'= 2', b'= 3'))
        with self.assertRaises(ValueError):
            self.apply('restore')
        self.assertEqual(self.apply('check'), [0, 3])

    def test_already_disabled(self):
        for path, raw in zip(self.files, self.raw):
            path.write_bytes(wear.RATE.sub(lambda m: m[1]+b'0', raw))
        self.assertEqual(self.apply('off'), [0, 0])
        self.assertFalse(self.backup.exists())
