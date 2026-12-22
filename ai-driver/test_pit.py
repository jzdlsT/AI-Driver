"""Exercise two installed pit splines without writing to the game."""
import os
from test_driver import ROOT, AC, execute, load_track

if __name__=='__main__':
    os.chdir(ROOT)
    for name in ('ks_zandvoort','ks_vallelunga/club_circuit'):
        track=AC/'content/tracks'/name
        for mode in ('false','true'):
            execute(f"adaptive={mode}\nfolder='{track.as_posix()}'\n"+load_track(track)+"dofile('test_pit.lua')")
