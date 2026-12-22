"""Matched pedal probes. Synthetic software regression only. No game API or telemetry fitting."""
from dataclasses import dataclass, asdict
import json
from math import sqrt, sin
from statistics import mean, stdev
from pathlib import Path


@dataclass(frozen=True)
class State:
    pedal: str
    v: float
    grip: float
    lateral: float
    position: float
    lag: float
    gear: int=3
    tyre: str='M'
    assist: bool=False


@dataclass(frozen=True)
class Trial:
    start: State
    level: float
    distance: float
    seconds: float
    speed: float
    slip: float
    yaw_error: float
    blocked: bool=False


def simulate(start,level,goal):
    # Reset for each branch. Simplified combined force, command delay and
    # saturation; not a tyre model calibrated to a specific car.
    v,t,x,slip,yaw=start.v,0.,0.,0.,0.
    sign=1 if start.pedal=='gas' else -1
    while x<goal:
        dt=.002
        demand=(level if t>=start.lag else start.position)*(9 if sign>0 else 15)
        capacity=sqrt(max(0,(9.81*start.grip)**2-start.lateral**2))
        extra=max(0,demand-capacity)
        slip=max(slip,.025*extra)
        yaw=max(yaw,.005*extra*abs(start.lateral))
        a=sign*min(demand,capacity)-.00035*v*v
        if v<=0 or t>4:
            return Trial(start,level,x,t,v,slip,yaw,True)
        if x+v*dt+.5*a*dt*dt>=goal:
            dt=2*(goal-x)/(v+sqrt(v*v+2*a*(goal-x)))
        x+=v*dt+.5*a*dt*dt
        v+=a*dt
        t+=dt
    return Trial(start,level,goal,t,v,slip,yaw)


def evaluate(groups):
    # One observation per independent matched triplet. Missing/failed branches
    # invalidate a batch instead of allowing favourable trials to be selected.
    results={'attempts':len(groups),'verdict':'unknown'}
    if len(groups)<5:
        return results
    if any(len(group)!=3 for group in groups):
        return results
    reference=groups[0][1]
    gains,losses,slips,yaws,times=[],[],[],[],[]
    for lo,base,hi in groups:
        s=base.start
        if (not lo.start==s==hi.start or s.assist or not 0<=lo.level<base.level<hi.level<=1
                or base.level!=s.position or s.pedal not in ('gas','brake')
                or any(t.blocked or t.distance!=reference.distance for t in (lo,base,hi))
                or (s.pedal,s.tyre,s.gear)!=(reference.start.pedal,reference.start.tyre,reference.start.gear)
                or abs(s.grip-reference.start.grip)>.05 or abs(s.v-reference.start.v)>1
                or abs(s.lateral-reference.start.lateral)>.5
                or (lo.level,base.level,hi.level)!=tuple(t.level for t in groups[0])):
            return results
        sign=1 if s.pedal=='gas' else -1
        gains.append(sign*(hi.speed-base.speed))
        losses.append(sign*(base.speed-lo.speed))
        slips.append(hi.slip-base.slip)
        yaws.append(hi.yaw_error-base.yaw_error)
        times.append(hi.seconds-base.seconds)
    gain=mean(gains)
    spread=2*stdev(gains)/sqrt(len(gains))
    results.update(gain_mps=gain,lower_cost_mps=mean(losses),spread=spread,extra_slip=mean(slips),
                   extra_yaw=mean(yaws),extra_seconds=mean(times))
    if gain-spread>.05 and mean(losses)>0 and max(slips)<.015 and max(yaws)<.04:
        results['verdict']='benefit'
    elif gain+spread<.02 and (mean(slips)>.005 or mean(yaws)>.01):
        results['verdict']='no_benefit'
    return results


def run():
    out=[]
    for pedal,v,goal in [('gas',27,20),('brake',55,36)]:
        for name,pos,grip,lat,delta in [('reserve',.42,1.06,4.,.045),
                                         ('saturated',.91,.8,5.,.045),
                                         ('tiny',.40,1.,3.,.001)]:
            groups=[]
            for i in range(20):
                s=State(pedal,v+.2*sin(i),grip+.01*sin(3*i),lat,pos,.055+.005*(i%4))
                groups.append([simulate(s,pos+d,goal) for d in (-delta,0,delta)])
            out.append(dict(case=name,pedal=pedal,summary=evaluate(groups),
                            trials=[[asdict(t) for t in g] for g in groups]))
    return out


if __name__=='__main__':
    data=run()
    target=Path(__file__).resolve().parents[1]/'build/ai/paired-040.json'
    target.parent.mkdir(exist_ok=True,parents=True)
    target.write_text(json.dumps(data,indent=2),encoding='utf8')
    for case in data:
        print(case['pedal'],case['case'],case['summary']['verdict'])
