import unittest
from summarize import analyze


class SummaryTests(unittest.TestCase):
    def run_log(self, text):
        return analyze(['[Lua: app] DriverSense start t=1.0 duration=90',
                        '[Lua: app] DriverSense stop t=94.0 reason=complete '+text])[0]

    def test_stop_without_metrics(self):
        run=self.run_log('')
        self.assertFalse(run['has_complete_image_log'])
        self.assertEqual(run['elapsed_s'],93)

    def test_truncated(self):
        self.assertEqual(self.run_log('base=1,2')['snapshot'],'malformed')

    def test_summary_only(self):
        empty='0,0,0,-,0,0,0,0,-,-,0,-,-,0,-,-'
        sample='4,0.09,4,0.35,2,1,1,3,30,30,1,60,60,2,18,17.5'
        result=self.run_log(f'base={empty} fg={sample} bg={empty}')
        self.assertTrue(result['has_complete_image_log'])
        self.assertEqual(result['image_samples'],2)
        self.assertEqual(result['groups']['fg']['ffb_span'],.35)
        self.assertEqual(result['groups']['fg']['callback_ms']['p95_upper_ms'],18)
