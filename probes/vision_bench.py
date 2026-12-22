"""CPU-only input cost and untrained CNN smoke test. No live desktop access."""
import argparse
import io
import json
import platform
import subprocess
from pathlib import Path
from time import perf_counter_ns
from hashlib import sha256

import numpy as np
import psutil
from PIL import Image, __version__ as pil_version
from threadpoolctl import threadpool_limits


def layers():
    rng = np.random.default_rng(42)
    return [rng.standard_normal((9*a, b), dtype=np.float32) / np.float32(3*np.sqrt(a))
            for a,b in [(3,16),(16,32),(32,64)]]


def forward(x, weights):
    for w in weights:
        patch = np.lib.stride_tricks.sliding_window_view(x, (3,3), axis=(0,1))[::2,::2]
        h,k = patch.shape[:2]
        x = np.maximum(0, patch.reshape(h*k,-1) @ w).reshape(h,k,-1)
    return x.mean(axis=(0,1))


def bench(frames, size, count, draft=False):
    weights=layers()
    times=[]
    for i in range(-20,count):
        data=frames[i%len(frames)]
        a=perf_counter_ns()
        with Image.open(io.BytesIO(data)) as im:
            if draft:
                im.draft('RGB',size)
            rgb=im.convert('RGB')
        b=perf_counter_ns()
        x=np.asarray(rgb.resize(size,Image.Resampling.BILINEAR),dtype=np.float32)/255
        c=perf_counter_ns()
        feature=forward(x,weights)
        end=perf_counter_ns()
        assert feature.shape==(64,) and np.isfinite(feature).all()
        if i>=0:
            times.append([b-a,c-b,end-c,end-a])
    ms=np.array(times)*1e-6
    return {k:dict(zip(('p50','p95','p99'),np.round(np.percentile(ms[:,j],[50,95,99]),3).tolist()))
            for j,k in enumerate(('jpeg','resize_normalize','conv','total'))}


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('images',type=Path,nargs='+')
    p.add_argument('--count',type=int,default=300)
    args=p.parse_args()
    frames=[f.read_bytes() for f in args.images]
    results={'python':platform.python_version(),'numpy':np.__version__,'pillow':pil_version,
             'memory_GiB':round(psutil.virtual_memory().total/2**30,2),'logical':psutil.cpu_count(),
             'frames':[{'sha256':sha256(data).hexdigest(),'size':Image.open(io.BytesIO(data)).size}
                       for data in frames], 'samples':args.count,'blas_threads':1,'units':'ms'}
    try:
        results['gpu_snapshot']=subprocess.check_output(['nvidia-smi','--query-gpu=name,memory.total,memory.free,driver_version',
                                                         '--format=csv,noheader'],text=True).strip()
    except (OSError,subprocess.CalledProcessError):
        results['gpu_snapshot']=None
    with threadpool_limits(limits=1,user_api='blas'):
        for size in ((64,64),(160,90),(320,180)):
            results[str(size)]=bench(frames,size,args.count)
            results['draft '+str(size)]=bench(frames,size,args.count,True)
    print(json.dumps(results,indent=2))
