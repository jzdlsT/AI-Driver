"""Verify the exact release archives, recovery on interrupted copy, rollback."""
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from package_app import FILES, FILES_068, HERE, REL
from update_022 import package_files
from update_069 import update

class Update069(unittest.TestCase):
    def setUp(self):
        tmp=TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.game=Path(tmp.name)
        (self.game/'acs.exe').touch()
        self.root=self.game/REL
        self.root.mkdir(parents=True)
        self.old=package_files('0.6.8',FILES_068)
        self.new=package_files('0.6.9',FILES)
        self.assertEqual(self.new,{f:(HERE/'AIDriver'/f).read_bytes() for f in FILES})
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
            if src.name=='AIDriver.lua':
                raise OSError('Injected copy interruption')
            return original(src,dest)
        with patch.object(Path,'replace',fail), self.assertRaisesRegex(OSError,'interruption'):
            update(self.game)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})

    def test_modules_and_controls(self):
        self.assertEqual(set(self.new)-set(self.old),{"benchmark.lua"})
        self.assertEqual({n for n,data in self.old.items() if self.new[n]!=data},
                         {'manifest.ini','AIDriver.lua','panel.lua','pit_exit.lua','group_search.lua','practice.lua'})
        self.assertIn(b'FLAGS = DISABLED_ONLINE',self.new['manifest.ini'])
        self.assertIn(b'FLAGS = HIDDEN_ONLINE',self.new['manifest.ini'])

    @patch('update_030.psutil.process_iter',return_value=[])
    def test_from_benchmark(self,_):
        prev=package_files('0.6.8.1',FILES)
        for name,data in prev.items():
            (self.root/name).write_bytes(data)
        update(self.game)
        self.assertEqual(self.snapshot(),{**self.new,**self.extra})
        update(self.game,rollback=True,rollback_to='0.6.8.1')
        self.assertEqual(self.snapshot(),{**prev,**self.extra})

    def test_running_and_custom(self):
        with patch('update_030.psutil.process_iter') as processes:
            processes.return_value=[type('Game',(),{'info':{'name':'acs.exe'}})()]
            with self.assertRaisesRegex(RuntimeError,'Exit'):
                update(self.game)
        self.assertEqual(self.snapshot(),{**self.old,**self.extra})
        (self.root/'action_trace.lua').write_text('local changes')
        before=self.snapshot()
        with self.assertRaisesRegex(RuntimeError,'modified'):
            update(self.game)
        self.assertEqual(self.snapshot(),before)
