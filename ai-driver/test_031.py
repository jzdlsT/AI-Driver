import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from package_app import OUT, REL, FILES_031 as FILES
from update_022 import package_files
import update_031 as app
from manual_report import export

INI=(b'[ASSISTS]\r\nIDEAL_LINE=1\r\nAUTO_SHIFTER=1\r\nSTABILITY_CONTROL=100\t; keep\r\n'
     b'ABS=2\r\nTRACTION_CONTROL=2\r\nDAMAGE=0\r\nFUEL_RATE=0\r\n')


class TestPractice(unittest.TestCase):
    def setUp(self):
        temp=TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.game=Path(temp.name)
        self.doc=self.game/'doc'
        self.back=self.game/'backup'
        self.paths=[self.doc/'cfg/assists.ini',self.doc/'templates/custom.ini']
        for p in self.paths:
            p.parent.mkdir(parents=True)
            p.write_bytes(INI)

    def test_profile(self):
        app.configure(self.doc,self.back)
        for p in self.paths:
            data=p.read_bytes()
            self.assertEqual(data,INI.replace(b'LINE=1',b'LINE=0').replace(b'SHIFTER=1',b'SHIFTER=0')
                             .replace(b'=100',b'=0').replace(b'=2',b'=1'))
        self.paths[0].write_bytes(data+b'OTHER=1\r\n')
        with self.assertRaises(ValueError):
            app.configure(self.doc,self.back,True)
        self.assertEqual(self.paths[1].read_bytes(),data)

    @unittest.skipUnless((OUT/'AIDriver-0.3.1.zip').is_file(),'Requires local release')
    @patch('update_031.psutil.process_iter',return_value=[])
    def test_install_and_failure(self, processes):
        game=self.game
        (game/'acs.exe').touch()
        dest=game/REL
        dest.mkdir(parents=True)
        old=package_files('0.3.0',app.NEW)
        new=package_files('0.3.1',FILES)
        for k,data in old.items():
            (dest/k).write_bytes(data)
        def verify(files):
            self.assertEqual({p.name:p.read_bytes() for p in dest.iterdir()},files)
        original=app.replace
        def locked(path,before,after):
            if path==self.paths[1]:
                raise PermissionError('busy')
            original(path,before,after)
        args=(game,self.doc,self.back)
        app.update(*args,dry=True)
        verify(old)
        with patch.object(app,'replace',locked),self.assertRaises(PermissionError):
            app.update(*args)
        verify(old)
        for p in self.paths:
            self.assertEqual(p.read_bytes(),INI)
        app.update(*args)
        app.update(*args)
        verify(new)
        app.update(*args,rollback=True)
        verify(old)
        for p in self.paths:
            self.assertEqual(p.read_bytes(),INI)

    def test_mixed_session(self):
        (self.doc/'out').mkdir()
        (self.doc/'logs').mkdir()
        (self.doc/'out/race_out.json').write_text(json.dumps({}))
        (self.doc/'logs/custom_shaders_patch.log').write_text('AIDriver | Start car')
        with self.assertRaisesRegex(ValueError,'mixed'):
            export(self.doc,self.doc/'test.csv')
        self.assertFalse((self.doc/'test.csv').exists())
