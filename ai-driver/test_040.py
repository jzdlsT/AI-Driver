from dataclasses import replace
from pathlib import Path
import os
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import grip_report
from test_driver import execute, ROOT
from paired_probe import State, simulate, evaluate, run
from package_app import OUT, REL, FILES_031, FILES_040 as FILES
from update_022 import package_files
from update_040 import update


class Shadow(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        previous=Path.cwd()
        with TemporaryDirectory() as tmp:
            try:
                os.chdir(ROOT)
                path=Path(tmp)/'capture.log'
                execute(f"destination='{path.as_posix()}'; dofile('test_grip.lua')")
                cls.lines=path.read_text().splitlines()
            finally:
                os.chdir(previous)

    def test_causal(self):
        block,=grip_report.sessions(self.lines)
        self.assertTrue(all(not x['v200'] for x in block['rows'][:136]))
        info=grip_report.summarize(block)
        self.assertTrue(info['integrity'])
        self.assertEqual(info['median_hz'],50)
        self.assertGreater(info['scored'],0)
        self.assertGreater(info['predictions'],info['scored'])
        self.assertAlmostEqual(info['mae_kmh'],.216,places=4)
        self.assertEqual(info['missing']['FL_pressure'],0)
        self.assertEqual(info['missing']['FL_section'],len(block['rows']))
        self.assertEqual(info['missing']['FL_radius'],1)
        self.assertAlmostEqual(info['channels']['rolling_scale']['FL'],1)
        self.assertEqual(info['channels']['same_sign_fraction'],1)
        # The final 1% -> 60% jump is now observed on every layout.
        self.assertEqual(grip_report.summarize(dict(block,rows=block['rows'][:-1]))['breaks'],2)
        self.assertEqual(block['rows'][-1]['s'],.6)
        self.assertEqual(info['breaks'],3)

    def test_discontinuous(self):
        for damaged in (self.lines[:-1],self.lines[:4]+self.lines[5:],
                        self.lines[:3]+['AD40|ROW|junk|']+self.lines[4:]):
            block,=grip_report.sessions(damaged)
            info=grip_report.summarize(block)
            self.assertFalse(info['integrity'])
            self.assertEqual(info['scored'],0)

    def test_export(self):
        with TemporaryDirectory() as tmp:
            p=Path(tmp)/'sample'
            p.write_text('\n'.join(self.lines*2))
            out=p.parent/'run'
            result=grip_report.export(p,out)
            self.assertEqual(len(result),2)
            self.assertTrue((out/'trace-2.csv').exists())
            with self.assertRaises(FileExistsError):
                grip_report.export(p,out)

    def test_pairs(self):
        self.assertEqual([a['summary']['verdict'] for a in run()],
                         ['benefit','no_benefit','unknown']*2)
        s=State('gas',30,1,1,.5,.05)
        groups=[[simulate(s,a,20) for a in (.46,.50,.54)] for _ in range(6)]
        groups[1][0]=replace(groups[1][0],blocked=True)
        self.assertEqual(evaluate(groups)['verdict'],'unknown')
        groups[1][0]=simulate(replace(s,v=31),.46,20)
        self.assertEqual(evaluate(groups)['verdict'],'unknown')

    @unittest.skipUnless((OUT/'AIDriver-0.4.0.zip').is_file(),'Needs pinned archive')
    @patch('update_030.psutil.process_iter',return_value=[])
    def test_installer(self,unused):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            (root/'acs.exe').touch()
            folder=root/REL
            folder.mkdir(parents=True)
            old=package_files('0.3.1',FILES_031)
            for name,data in old.items():
                (folder/name).write_bytes(data)
            def check(expected):
                self.assertEqual({f.name:f.read_bytes() for f in folder.iterdir()},expected)
            update(root,True)
            check(old)
            update(root)
            check(package_files('0.4.0',FILES))
            update(root,rollback=True)
            check(old)
