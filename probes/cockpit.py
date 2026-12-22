"""M1 offline B-input experiment. No SDK, labels, coordinates or control output."""
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
from math import isfinite
from time import perf_counter_ns
from PIL import Image
import numpy as np


@dataclass(frozen=True)
class View:
    scene: np.ndarray
    dial: np.ndarray | None
    status: str


def red_fraction(rgb):
    # Only a cue for the red gloves on the baseline Abarth. Not an OCR score.
    r,g,b = rgb.astype(np.int16).transpose(2,0,1)
    return float(((r>100) & (5*r>8*g) & (5*r>8*b)).mean())


def decode(jpeg, size=(160,90)):
    with Image.open(BytesIO(jpeg)) as raw:
        if raw.format!='JPEG' or raw.size!=(1280,720):
            raise ValueError('unexpected capture profile')
        rgb=raw.convert('RGB')
    dial=np.asarray(rgb.crop((580,420,700,525)))
    scene=np.asarray(rgb.resize(size,Image.Resampling.BILINEAR))
    return scene,dial


class FrameGate:
    """Times in seconds on one monotonic clock. Stale/frozen inputs fail closed.

    Thresholds are provisional for 20 Hz. Tick poll() independently of arrivals.
    Repeated scenery is ambiguous (standstill is possible); do not infer speed.
    """
    def __init__(self, deadline=.15, freeze=.30):
        self.deadline, self.freeze = deadline,freeze
        self.latest=self.last_change=self.signature=self.view=None
        self.reason='no_frame'

    def reject(self,reason):
        self.view=None
        self.reason=reason

    def poll(self,now):
        if self.latest is None or self.view is None:
            return None
        if not isfinite(now) or not 0<=now-self.latest<=self.deadline:
            return self.reject('stale')
        if now-self.last_change>=self.freeze:
            return self.reject('unchanged')
        return self.view

    def push(self,jpeg,captured,now):
        if not isfinite(captured) or not isfinite(now) or not 0<=now-captured<=self.deadline:
            return self.reject('stale')
        if self.latest is not None and captured<=self.latest:
            return self.reject('out_of_order')
        self.latest=captured
        try:
            scene,dial=decode(jpeg)
        except (ValueError,OSError,TypeError,Image.DecompressionBombError):
            return self.reject('invalid')
        # Keep the instrument panel, mirrors and moving glove outside the motion check.
        road=scene[24:43,61:147]
        if np.ptp(road)<8:
            return self.reject('flat')
        sig=sha256(road.tobytes()).digest()
        if sig!=self.signature:
            self.signature,self.last_change=sig,captured
        suspect=red_fraction(dial)>.08
        self.reason='dial_masked' if suspect else 'ok'
        # The low-res view still contains the glove exactly as seen by the driver.
        self.view=View(scene,None if suspect else dial,self.reason)
        return self.poll(now)


def compare(paths):
    """Compare visual evidence, not vehicle state. Source files stay local."""
    rows=[]
    for path in paths:
        data=path.read_bytes()
        start=perf_counter_ns()
        scene,dial=decode(data)
        fraction=red_fraction(dial)
        elapsed=(perf_counter_ns()-start)/1e6
        row=dict(sha256=sha256(data).hexdigest(),dial_red_fraction=fraction,
                 mask=fraction>.08,decode_and_crop_ms=round(elapsed,3))
        for w,h in [(160,90),(320,180)]:
            small=scene if w==160 else decode(data,(w,h))[0]
            k=1280//w
            region=small[420//k:525//k,580//k:700//k]
            row[str(w)]=red_fraction(region)
        rows.append(row)
    return rows


if __name__=='__main__':
    import argparse,json
    from pathlib import Path
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('folder',type=Path)
    args=p.parse_args()
    rows=compare(sorted(args.folder.glob('Screenshot_abarth500_drift_*.jpg')))
    if not rows:
        p.error('No baseline cockpit frames found')
    print(json.dumps(dict(samples=len(rows),unique=len({r['sha256'] for r in rows}),
        flagged=sum(r['mask'] for r in rows),
        p95_ms=round(float(np.percentile([r['decode_and_crop_ms'] for r in rows],95)),3),
        rows=rows),indent=2))
