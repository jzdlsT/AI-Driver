"""Exercise real adapter callbacks with two local layouts and shared mock CSP storage."""
from test_driver import ROOT, load_track, AC, execute
from package_app import OUT
import os

if __name__=='__main__':
    os.chdir(ROOT)
    OUT.mkdir(exist_ok=True, parents=True)
    code='gt=true manual=true transferTrial=true trialStorage={}\n'
    for name,track,runs in [('source','ks_zandvoort',6),('transfer','ks_vallelunga/classic_circuit',2),
                            ('cold','ks_vallelunga/classic_circuit',2)]:
        if name=='cold':
            code+='trialStorage={}\n'
        code+=f"slug='042-{name}' runs={runs} matched=nil\n"
        code+=load_track(AC/'content/tracks'/track)
        code+="dofile('benchmark.lua')\n"
        code+="assert(matched and matched>0)\n" if name=='transfer' else "assert(matched==0)\n"
    execute(code)
