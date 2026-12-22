"""Verify the exact release archives, recovery on interrupted copy, rollback."""
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from package_app import FILES_043 as FILES, FILES_042, REL
from update_022 import package_files
from update_043 import update

class Update043(unittest.TestCase):
    def setUp(self):
        tmp=TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.game=Path(tmp.name)
        (self.game/'acs.exe').touch()
        self.root=self.game/REL
        self.root.mkdir(parents=True)
        self.old=package_files('0.4.2',FILES_042)
        self.new=package_files('0.4.3',FILES)
        self.assertIn(b'VERSION = 0.4.3',self.new['manifest.ini'])
        self.extra={'personal_notes.txt':b'untouched'}
        for name,data in {**self.old,**self.extra}.items():
            (self.root/name).write_bytes(data)

    def snapshot(self):
        return {p.name:p.read_bytes() for p in self.root.iterdir()}

    @patch('update_030.psutil.process_iter',return_value=[])
    def test_roundtrip(self,_):
        update(self.game,True)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})
        update(self.game)
        update(self.game)
        self.assertEqual(self.snapshot(),{**self.new,**self.extra})
        update(self.game,rollback=True)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})

    @patch('update_030.psutil.process_iter',return_value=[])
    def test_interrupted(self,_):
        original=Path.replace
        def fail(src,dest):
            if src.name=='driver.lua':
                raise OSError('Injected copy interruption')
            return original(src,dest)
        with patch.object(Path,'replace',fail), self.assertRaisesRegex(OSError,'interruption'):
            update(self.game)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})

    def test_running_and_custom(self):
        with patch('update_030.psutil.process_iter') as processes:
            processes.return_value=[type('Game',(),{'info':{'name':'acs.exe'}})()]
            with self.assertRaisesRegex(RuntimeError,'Exit'):
                update(self.game)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})
        (self.root/'response.lua').write_text('local changes')
        before=self.snapshot()
        with self.assertRaisesRegex(RuntimeError,'modified'):
            update(self.game)
        self.assertEqual(self.snapshot(),before)
