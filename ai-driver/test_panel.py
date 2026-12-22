"""Offline UI checks. Only writes render commands to the local build directory."""
from contextlib import chdir
import unittest

from test_driver import ROOT, execute


class PanelTest(unittest.TestCase):
    def test_render_and_handover(self):
        (ROOT.parent / "build" / "ai").mkdir(parents=True, exist_ok=True)
        with chdir(ROOT):
            execute((ROOT / "test_panel.lua").read_text(encoding="utf-8"))
