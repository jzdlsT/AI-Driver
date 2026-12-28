"""Synthetic log fixtures. No game output is created or modified."""
import unittest
from check_laps import inspect_log, match_results, corroborate


def sample():
    events = [
        'Ready 0.1.1',
        'Start abarth500 test-short length=1700.00 lap=0',
        'CROSS count=1 valid=false ACms=20000 covered=400',
        *(f'RUN t={i}.1 m={400+i*20} kmh=72 gas=0.40/0.40 out=0' for i in range(85)),
        'CROSS count=2 valid=true ACms=85000 covered=1700.0',
    ]
    return ['   23 M [Lua] AIDriver | '+e for e in events]


def results():
    return {'track': 'test', 'trackConfiguration': 'short', 'players': [{'car': 'abarth500'}],
            'sessions': [{'type': 4, 'laps': [{'car': 0, 'time': 85000, 'cuts': 0}]}]}


class TestAudit(unittest.TestCase):
    def test_hotlap_timing_start(self):
        s=sample()
        s[2]='AIDriver | TIMING_START count=0 m=400 t=12'
        s[-1]=s[-1].replace('count=2','count=1')
        self.assertEqual(match_results(inspect_log(s),results(),True)['matched'],1)
        s[2]=s[2].replace('count=0','count=1')
        self.assertEqual(match_results(inspect_log(s),results(),True)['matched'],0)

    def test_repeated_counter_after_cut(self):
        ok, cut = 'LAP VALID: 1 CUTS:0, COUNT: 2', 'LAP VALID: 0 CUTS:1, COUNT: 2'
        for rows, expected in [([ok, cut],1),([ok,cut,cut],1),([cut,ok],0),([ok,cut,ok],0)]:
            audit = inspect_log(sample())
            corroborate(audit,rows)
            race = results()
            race['sessions'][0]['laps'][0].update(lap=1,sectors=[40000,45000])
            self.assertEqual(match_results(audit,race,True)['matched'],expected)
        audit = inspect_log(sample())
        corroborate(audit,[ok,cut])
        self.assertEqual(match_results(audit,results(),True)['matched'],0)

    def test_background_and_recovery(self):
        s = [line+' bg=1 mode=Drive' if 'RUN ' in line else line for line in sample()]
        s.insert(2, 'AIDriver focus=false')
        for events, valid, bg in [
            ([], 1, 1),
            (['AIDriver focus=true', 'AIDriver focus=false'], 1, 0),
            (['AIDriver recovery=Rejoin', 'AIDriver recovery=Complete'], 0, 0),
        ]:
            a = match_results(inspect_log(s[:5]+events+s[5:]), results(), True)
            self.assertEqual((a['matched'], a['background_matched']), (valid, bg))
        s[8] = s[8].replace('bg=1', 'bg=0')
        self.assertFalse(inspect_log(s)['crossings'][-1]['background'])

    def test_ac_lap_flag(self):
        ok = 'LAP VALID: 1 CUTS:0, COUNT: 2'
        for rows in ([], [ok,ok], [ok.replace('CUTS:0','CUTS:1')],
                     [ok.replace('VALID: 1','VALID: 0')], [ok]):
            audit = inspect_log(sample())
            corroborate(audit, rows)
            self.assertEqual(match_results(audit,results(),True)['matched'], int(rows == [ok]))

    def test_match_only_once(self):
        audit = match_results(inspect_log(sample()*2), results(), True)
        self.assertEqual(audit['matched'], 1)
        self.assertEqual(audit['best_ms'], 85000)
        self.assertEqual(audit['crossings'][0]['reason'], 'first crossing after activation')

    def test_numbered_sectors(self):
        for lap,split,expected in [(1,45000,1),(0,45000,0),(1,45001,0)]:
            race = results()
            race['sessions'][0]['laps'][0].update(lap=lap,sectors=[40000,split])
            self.assertEqual(match_results(inspect_log(sample()),race,True)['matched'],expected)

    def test_interruptions(self):
        clean = sample()
        for bad in [clean[:20]+clean[21:], clean[:20]+['AIDriver | Car reset']+clean[20:],
                    clean[:20]+['AIDriver | RUN t=bad']+clean[20:],
                    clean[:2]+clean[3:], [], clean[:-1]]:
            self.assertEqual(match_results(inspect_log(bad), results(), True)['matched'], 0)

    def test_invalid_or_delayed_telemetry(self):
        for old,new in [('valid=true','valid=false'), ('1700.0','1500.0'),
                        ('85000','74000'), ('count=2','count=5'), ('out=0','out=4'),
                        ('/0.40','/0.00'), ('kmh=72','kmh=nan')]:
            lines = sample()
            if old == '1700.0':
                lines[-1] = lines[-1].replace(old, new)
            else:
                lines = [s.replace(old, new) for s in lines]
            self.assertIsNotNone(inspect_log(lines)['crossings'][-1]['reason'], old)

    def test_short_excursion_requires_game_verdict(self):
        lines=sample()
        lines[8]=lines[8].replace('out=0','out=4')
        self.assertIn('out=4',lines[8])
        for valid in [0,1]:
            audit=inspect_log(lines)
            corroborate(audit,[f'LAP VALID: {valid} CUTS:0, COUNT: 2'])
            self.assertEqual(match_results(audit,results(),True)['matched'],valid)

    def test_result_mismatch(self):
        self.assertEqual(match_results(inspect_log(sample()), results(), False)['matched'], 0)
        for patch in [{'track': 'other'}, {'trackConfiguration': 'other'}, {'players': []},
                      {'players': [{'car': 'other'}]}, {'sessions': []}]:
            self.assertEqual(match_results(inspect_log(sample()), results() | patch, True)['matched'], 0)
        for patch in [{'cuts': 1}, {'time': 84999}, {'car': 1}, {'valid': False}]:
            race = results()
            race['sessions'][0]['laps'][0].update(patch)
            self.assertEqual(match_results(inspect_log(sample()), race, True)['matched'], 0)


if __name__ == '__main__':
    unittest.main()
