"""Offline engineering experiment tests. No game files or active session required."""
import json
import os
import unittest
from test_driver import ROOT, execute


class IntervalTests(unittest.TestCase):
    def run_lua(self, program):
        previous = os.getcwd()
        try:
            os.chdir(ROOT)
            execute(program)
        finally:
            os.chdir(previous)

    def test_bracket(self):
        self.run_lua("dofile('test_interval.lua')")

    def test_045_short_clips_cannot_score(self):
        # Optional local negative control. Never publish the raw recordings.
        source = (ROOT.parent / "data/raw/045-ferrari-zandvoort-session13"
                  / "clips-833-864.json")
        if not source.is_file():
            self.skipTest("Private 0.4.5 trace not available")
        clips = json.loads(source.read_text(encoding="utf-8"))
        self.assertEqual(len(clips), 32)
        program = ["local E=dofile('experiments/interval.lua')"]
        for head, frames in clips:
            self.assertEqual(head["session"], "13")
            self.assertLess(float(frames[-1]["time"]) - float(frames[0]["time"]), 1)
            self.assertTrue(all("heading" not in r for r in frames))
            # Even granting valid control throughout, a heading cannot be
            # inferred from steering, so no trace can be matched at entry.
            encoded = []
            for r in frames:
                encoded.append(("{time=%f,distance=%f,speed=%f,gear=%d,"
                                "offset=%f,status='ok'}") %
                               (float(r["time"]), float(r["s"]) * 4189.69,
                                float(r["kmh"]) / 3.6, int(r["gear"]), float(r["error"])))
            program.append("assert(E.measure({length=4189.69,start=%f,span=100,"
                           "maxGap=.15,maxRate=120},{context='audit',action='base',"
                           "outcome='ok',frames={%s}}).reason=='missing')" %
                           (float(head["s"]) * 4189.69, ",".join(encoded)))
        self.run_lua("\n".join(program))


if __name__ == '__main__':
    unittest.main()
