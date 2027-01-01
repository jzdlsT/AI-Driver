"""Run the exact Lua controller on a simple bicycle model. No game input or copied assets."""
import ctypes as c
from pathlib import Path
import os, struct, shutil, argparse, math, bisect
import re

ROOT = Path(__file__).resolve().parent
AC = Path(r"D:\SteamLibrary\steamapps\common\assettocorsa")
def read_track(folder):
    data=(folder/"ai/fast_lane.ai").read_bytes()
    version,n=struct.unpack_from("<ii",data)
    if version!=7 or n<50 or 20+92*n>len(data):
        raise ValueError("Unsupported or incomplete lane")
    records=[struct.unpack_from("<4fi",data,16+20*i) for i in range(n)]
    if struct.unpack_from("<i",data,16+20*n)[0]!=n:
        raise ValueError("Missing lane widths")
    sides=[struct.unpack_from("<ff",data,20+20*n+72*i+20) for i in range(n)]
    xy=[(v[0],v[2]) for v in records]
    s=[0.]
    for a,b in zip(xy,xy[1:]+xy[:1]):
        s.append(s[-1]+math.dist(a,b))
    return xy,sides,s

def load_track(folder):
    xy,sides,s=read_track(folder)
    n=len(xy)
    def point(distance):
        i=bisect.bisect_right(s,distance)-1
        k=(distance-s[i])/(s[i+1]-s[i])
        return [a+k*(b-a) for a,b in zip(xy[i],xy[(i+1)%n])]+list(sides[i])
    count=math.floor(s[-1]/1.8+.5)
    points=[point(s[-1]*i/count) for i in range(count)]
    assert all(0<x[2]<100 and 0<x[3]<100 for x in points)
    return "length=%.9f\npoints={"%s[-1]+",".join("{%.8f,%.8f,%.4f,%.4f}"%tuple(a) for a in points)+"}\n"

def execute(source):
    bin_dir=Path(shutil.which("texlua")).parent
    with os.add_dll_directory(str(bin_dir)):
        lib=c.CDLL(str(next(bin_dir.glob("MiKTeX*-lua53.dll"))))
    lib.luaL_newstate.restype=c.c_void_p
    L=c.c_void_p(lib.luaL_newstate())
    lib.luaL_openlibs(L)
    lib.lua_tolstring.restype=c.c_char_p
    try:
        if lib.luaL_loadstring(L,source.encode()) or lib.lua_pcallk(L,0,0,0,0,None):
            raise RuntimeError(lib.lua_tolstring(L,-1,None).decode())
    finally:
        lib.lua_close(L)

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--track",default="ks_vallelunga/club_circuit")
    p.add_argument("--benchmark",action="store_true")
    p.add_argument("--manual",action="store_true",help="Model manual shift feedback in the GT benchmark")
    p.add_argument("--handoff",action="store_true")
    p.add_argument("--gt",action="store_true",help="Use a synthetic rear-drive GT vehicle")
    p.add_argument("--laps",type=int,choices=range(2,21),default=5)
    args=p.parse_args()
    if not re.fullmatch(r"[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)?",args.track):
        p.error("Expected a track ID and optional layout ID")
    os.chdir(ROOT)
    (ROOT.parent/"build/ai").mkdir(exist_ok=True,parents=True)
    if args.handoff:
        if args.track!='ks_vallelunga/club_circuit':
            p.error("Handoff fixture requires Vallelunga Club")
        args.laps=3
    if args.gt and args.handoff:
        p.error("Handoff fixture uses the Abarth only")
    script="benchmark.lua" if args.benchmark or args.handoff or args.gt else "test_driver.lua"
    slug=args.track.replace("/","-")
    if args.manual and not args.gt:
        p.error('Use --manual with --gt')
    execute(f"slug='{slug}'\nruns={args.laps}\nhandoff={str(args.handoff).lower()}\ngt={str(args.gt).lower()}\nmanual={str(args.manual).lower()}\n"+load_track(AC/"content/tracks"/args.track)+(ROOT/script).read_text(encoding="utf8"))
