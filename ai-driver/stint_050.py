"""Offline only. Synthetic GT plants, local geometry. No game or controller input."""
from pathlib import Path
import hashlib
import json
import tempfile
import zipfile
import shutil
import argparse
import os
import time
from test_driver import ROOT, AC, load_track, execute

STINT = """
package.path='./AIDriver/?.lua;'..package.path
gt,manual,trainingHz,trainingSeconds=true,true,30,15000
local saved,first,events={},true,0
local function report(msg)
  if stream then stream:write(msg..'\\n') else print(msg) end
end
function trainingTest(ac,ui,car,sim)
  sim.rainWetness,sim.rainIntensity,sim.roadTemperature=0,0,34
  car.tractionControlMode,car.absMode,car.ffbMultiplier=3,3,1
  ac.getTyresName=function() return 'M' end
  ac.storage=function(layout,k)
    if layout.mode then layout.mode='training' layout.goal=runs-1 layout.pilot043=mode end
    saved[k]=saved[k] or layout
    return saved[k]
  end
  ui.button=function(label)
    if first and label:find('Drive') then first=false return true end
  end
  ui.checkbox=function(label)
    if fixed and not frozen and label:find('固定对照') then frozen=true return true end
    return false
  end
  ui.inputText=function(_,s) return s end
  local sink=ac.log
  ac.log=function(msg)
    if msg:find('^AD50 F ') then events=events+1
    elseif msg:find('^AD50 ') or msg:find('CROSS count=') or msg:find('^AIDriver error') then report(msg) end
    assert(not msg:find('AD50 disabled'),msg)
    sink(msg)
  end
end
function dashboardTest(ui,car,sim,t)
  car.timestamp=t*1000
  sim.isWindowForeground=math.floor(t/17)%2==0
end
dofile('benchmark.lua')
report('FINISH '..tostring(trainingResult)..' '..events)
if mode~='self' or fixed or old then assert(events==0) end
assert(trainingResult~=nil)
"""


def baseline(folder):
    archive = ROOT.parent/'build/ai/AIDriver-0.4.5.zip'
    digest = '51870c1e87b03b2d224ad388bf358b8661bc2b5ba7557a46e411af3a12516e13'
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == digest
    target = folder/'AIDriver'
    target.mkdir()
    with zipfile.ZipFile(archive) as package:
        for name in package.namelist():
            (target/Path(name).name).write_bytes(package.read(name))
    shutil.copyfile(ROOT/'benchmark.lua',folder/'benchmark.lua')


def run(layout, car, laps, mode, logfile=None):
    slug = {'zand':'ks_zandvoort', 'club':'ks_vallelunga/club_circuit'}[layout]
    source = load_track(AC/'content/tracks'/slug)
    steer, variant = (.279,'narrow-lock') if car=='narrow' else (.483,'wide-lock')
    flags = (f"slug='{slug}' runs={laps+1} trainingSteer={steer} trainingVariant='{variant}' "
             f"mode='{'self' if mode=='fixed' else mode}' fixed={str(mode=='fixed').lower()}\n")
    if car == 'light':
        flags += 'plant050={drive=.61,brake=8.1,grip=.77,aero=0,fade=.33}\n'
    elif car == 'aero':
        flags += 'plant050={drive=1.33,brake=16,grip=1.13,aero=.002,fade=.05}\n'
    if logfile:
        flags += "stream=assert(io.open(" + json.dumps(Path(logfile).resolve().as_posix(), ensure_ascii=False) + ", 'w'))\n"
    old = Path.cwd()
    start = time.monotonic()
    try:
        with tempfile.TemporaryDirectory() as folder:
            if mode=='old':
                baseline(Path(folder))
                flags+="old=true mode='self'\n"
            os.chdir(folder if mode=='old' else ROOT)
            try:
                execute(source + flags + STINT + 'if stream then stream:close() end')
            finally:
                os.chdir(old)
    finally:
        os.chdir(old)
    print('runtime', round(time.monotonic()-start, 3))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('layout', choices=['zand','club'])
    parser.add_argument('car', choices=['narrow','wide','light','aero'])
    parser.add_argument('laps', type=int)
    parser.add_argument('mode', choices=['self','fixed','entry','rollout','old'])
    run(**vars(parser.parse_args()))
