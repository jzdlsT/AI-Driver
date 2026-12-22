"""Exercise release changes in a temporary directory, never on the game files."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from update_022 import FILES, switch
from package_app import OUT, REL
APP_FILES=FILES+('experience.lua',)
from update_022 import package_files
from update_025 import update
import update_030


class UpdateTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.old = {name: b'old' for name in FILES}
        self.new = {name: b'new' for name in FILES}
        for name in FILES:
            (self.folder/name).write_bytes(self.old[name])

    def contents(self):
        return {p.name: p.read_bytes() for p in self.folder.iterdir()}

    def test_round_trip(self):
        switch(self.folder, self.old, self.new, True)
        self.assertEqual(self.contents(), self.old)
        for _ in range(2):
            switch(self.folder, self.old, self.new)
            self.assertEqual(self.contents(), self.new)
        switch(self.folder, self.new, self.old)
        self.assertEqual(self.contents(), self.old)

    def test_local_edit(self):
        (self.folder/'driver.lua').write_bytes(b'edited')
        before = self.contents()
        with self.assertRaises(RuntimeError):
            switch(self.folder, self.old, self.new)
        self.assertEqual(self.contents(), before)

    @unittest.skipUnless(all((OUT/f'AIDriver-{v}.zip').exists() for v in ('0.2.4','0.2.5')),
                         'Requires the original local release archives')
    @patch('update_024.psutil.process_iter',return_value=[])
    def test_verified_packages(self, _):
        (self.folder/'acs.exe').touch()
        dest=self.folder/REL
        dest.mkdir(parents=True)
        old,new=[package_files(v,APP_FILES) for v in ('0.2.4','0.2.5')]
        def contents():
            return {p.name:p.read_bytes() for p in dest.iterdir()}
        for name,data in old.items():
            (dest/name).write_bytes(data)
        update(self.folder,dry=True)
        self.assertEqual(contents(),old)
        update(self.folder)
        self.assertEqual(contents(),new)
        update(self.folder,rollback=True)
        self.assertEqual(contents(),old)
        (dest/'experience.lua').write_bytes(b'edited')
        with self.assertRaises(RuntimeError):
            update(self.folder)
        self.assertEqual((dest/'experience.lua').read_bytes(),b'edited')

    def test_interrupted_install(self):
        replace = Path.replace
        def interrupted(path, dest):
            if path.name == 'manifest.ini':
                raise PermissionError('locked')
            return replace(path, dest)
        with patch.object(Path, 'replace', interrupted), self.assertRaises(PermissionError):
            switch(self.folder, self.old, self.new)
        self.assertEqual(self.contents(), self.old)

    @unittest.skipUnless(all((OUT/f'AIDriver-{v}.zip').exists() for v in ('0.2.5','0.3.0')),
                         'Requires pinned local archives')
    @patch('update_030.psutil.process_iter',return_value=[])
    def test_modules_and_reversal(self, processes):
        (self.folder/'acs.exe').touch()
        dest=self.folder/REL
        dest.mkdir(parents=True)
        old=package_files('0.2.5',update_030.OLD)
        new=package_files('0.3.0',update_030.NEW)
        def verify(expected):
            self.assertEqual({p.name:p.read_bytes() for p in dest.iterdir()},expected)
        for key,data in old.items():
            (dest/key).write_bytes(data)
        update_030.update(self.folder,dry=True)
        verify(old)
        replace=Path.replace
        def fail(path,target):
            if path.name=='manifest.ini':
                raise PermissionError('busy')
            return replace(path,target)
        with patch.object(Path,'replace',fail),self.assertRaises(PermissionError):
            update_030.update(self.folder)
        verify(old)
        update_030.update(self.folder)
        update_030.update(self.folder)
        verify(new)
        with patch.object(Path,'replace',fail),self.assertRaises(PermissionError):
            update_030.update(self.folder,rollback=True)
        verify(new)
        update_030.update(self.folder,rollback=True)
        verify(old)
        (dest/'speed_plan.lua').write_bytes(b'local edit')
        with self.assertRaises(RuntimeError):
            update_030.update(self.folder)
        verify(dict(old,**{'speed_plan.lua':b'local edit'}))


if __name__ == '__main__':
    unittest.main()
