"""Verify the exact release archives, recovery on interrupted copy, rollback."""
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from package_app import FILES_069, FILES_0711 as FILES, HERE, REL
from update_022 import package_files
from update_070 import update

class Update070(unittest.TestCase):
    def setUp(self):
        tmp=TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.game=Path(tmp.name)
        (self.game/'acs.exe').touch()
        self.root=self.game/REL
        self.root.mkdir(parents=True)
        self.old=package_files('0.6.9',FILES_069)
        self.new=package_files('0.7.0',FILES)
        self.assertIn(b'VERSION = 0.7.0',self.new['manifest.ini'])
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
        # The current sources have advanced. This test checks the pinned 0.7.0 archive.
        self.assertEqual(set(self.new)-set(self.old),{'axle_budget.lua','tyre_state.lua'})
        self.assertEqual({n for n,data in self.old.items() if self.new[n]!=data},
                         {'manifest.ini','AIDriver.lua','benchmark.lua','corridor.lua',
                          'group_search.lua','pit_exit.lua','practice.lua','dashboard.lua',
                          'dynamics.lua','steering_response.lua','panel.lua'})
        self.assertIn(b'FLAGS = DISABLED_ONLINE',self.new['manifest.ini'])
        self.assertIn(b'FLAGS = HIDDEN_ONLINE',self.new['manifest.ini'])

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

    @patch('update_030.psutil.process_iter',return_value=[])
    def test_patch_path(self,_):
        patch_files=package_files('0.6.9.1',FILES_069)
        for name,data in patch_files.items():
            (self.root/name).write_bytes(data)
        update(self.game)
        self.assertEqual(self.snapshot(),{**self.new,**self.extra})
        update(self.game,rollback=True,rollback_to='0.6.9.1')
        self.assertEqual(self.snapshot(),{**patch_files,**self.extra})
