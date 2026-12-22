"""Create a self-contained local report from the offline benchmark with no track mesh or source telemetry."""
from pathlib import Path
import csv
import json
from statistics import median

ROOT=Path(__file__).resolve().parents[1]/'build/ai'
NAMES={'ks_vallelunga-club_circuit':'Vallelunga Club','magione':'Magione','ks_silverstone-national':'Silverstone National'}
def read(path):
    with path.open(newline='', encoding='utf8') as f:
        return list(csv.DictReader(f))
def fmt(t):
    return f'{int(t//60)}:{t%60:06.3f}'

def compile_data():
    entries=[]
    for slug,title in NAMES.items():
        full=read(ROOT/f'laps-{slug}.csv')
        assert len(full)==75 and all(r.get('model_valid',r['inside'])=='true' for r in full)
        base=[r for r in full if r['scenario']=='base' and int(r['lap'])>1]
        clock=[float(r['offline_seconds']) for r in base]
        i=clock.index(min(clock))
        trace=read(ROOT/f'trace-{slug}.csv')
        pts=[[round(float(r[k]),4) for k in ('progress','speed_kmh','steer','gas','brake')]
             for r in trace if int(r['lap'])==i+1]
        assert pts and pts[0][0]<.01 and pts[-1][0]>.99
        scenarios=[]
        for key,name in [('base','标准'),('lowfps','低帧率'),('highfps','高帧率'),('lowgrip','低抓地'),('jitter','帧间隔波动')]:
            s=[r for r in full if r['scenario']==key and int(r['lap'])>1]
            assert len(s)==14
            ts=[float(r['offline_seconds']) for r in s]
            scenarios.append([name,s[0]['hz'],s[0]['grip'],fmt(min(ts)),fmt(median(ts[-3:]))])
        entries.append(dict(title=title,lap=i+2,best=fmt(clock[i]),peak=base[i]['peak_kmh'],
                            gain=f'{clock[0]-clock[i]:.3f}',rows=scenarios,points=pts,times=clock))
    return entries

template="""<!DOCTYPE html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>AI驾驶 · 离线测试 010</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#0e161e;color:#f3f8fa;font:15px/1.6 "Microsoft YaHei",sans-serif;font-variant-numeric:tabular-nums}
main{max-width:1020px;padding:28px 4vw 48px;margin:auto}header,section{border-bottom:1px solid #34404d;padding:15px 0 24px}
label,small,p{color:#aebdca}header small{letter-spacing:.12em;color:#5fe4c2}h1{font-size:30px;margin:6px 0}h2{font-size:18px;margin:0 0 10px}
button{color:#d2e3f1;border:1px solid #475665;border-radius:5px;background:none;padding:9px 16px;margin:5px 6px 0 0;cursor:pointer}
button[aria-pressed=true]{background:#5fe4c2;color:#092721;border-color:transparent;font-weight:700}
.stats{display:flex;gap:6%;flex-wrap:wrap;margin:10px 0 15px}strong{display:block;font:600 clamp(21px,4vw,32px) Consolas,monospace}
svg{width:100%;height:auto;display:block;overflow:visible}svg text{fill:#a7bbce;font:13px Consolas,monospace}
table{width:100%;border-collapse:collapse;text-align:right}th,td{padding:8px 3px;border-bottom:1px solid #263645}td:first-child,th:first-child{text-align:left}
th{color:#aebdca;font-weight:400}#reading{font:15px/2 Consolas,monospace;color:#b8dafe}#line{touch-action:pan-y}
@media(max-width:550px){main{padding:14px}table{font-size:12px}.stats{gap:14px}button{padding:6px 9px}}
</style>
<main><header><small>AI驾驶　/　工程记录 010　·　2026-12-17</small>
<h1>离线圈速与操控</h1><p>使用本机赛道路线和简化车辆模型。所有时间均为离线计算值，尚无《神力科莎》游戏计时成绩。</p>
<nav id="tabs"></nav></header>
<section><div class="stats" id="stats"></div><svg viewBox="0 0 840 125" id="laps"></svg>
<small>标准组 60 Hz，首圈起步不计入成绩。每圈结束后按偏差和滑移调整下一圈目标速度。</small></section>
<section><h2 id="title"></h2><div id="reading"></div><svg id="line" viewBox="0 0 840 310"></svg>
<small>横轴为赛道进度，移动指针或拖动滑块查看控制信号。转向范围为 −1 到 1，油门和刹车为 0 到 100%。</small>
<input type="range" id="cursor" aria-label="赛道进度" min="0" max="1000" value="500" style="width:100%;accent-color:#5fe4c2"></section>
<section><h2>五种工况</h2><table><thead><tr><th>工况</th><th>频率 Hz</th><th>抓地系数倍率</th><th>最快圈</th><th>末三圈中位数</th></tr></thead><tbody id="rows"></tbody></table></section>
<p>每组 15 圈，包含 1 圈起步和 14 圈计时。低帧率、高帧率与帧间隔波动组也改变了转向延迟或转向增益。模型近似了轮胎合力上限与换挡动力中断，未模拟完整轮胎温度、悬挂、路肩及其他车辆。</p></main>
<script>
const data=DATA_HERE, by=id=>document.getElementById(id)
let active=0
function text(x,y,s){return '<text x="'+x+'" y="'+y+'">'+s+'</text>'}
function poly(a,color){return '<polyline fill="none" stroke="'+color+'" stroke-width="2.2" stroke-linejoin="round" points="'+a.join(' ')+'"/>'}
function show(k){
 active=k;const d=data[k],t=d.times,m=Math.min(...t),M=Math.max(...t)
 Array.from(by('tabs').children).forEach((v,i)=>v.setAttribute('aria-pressed',i===k))
 by('stats').innerHTML=[['最快圈 · 标准组',d.best],['相比第 2 圈快',d.gain+' s'],['最快圈峰值',d.peak+' km/h']].map(([l,v])=>'<div><label>'+l+'</label><strong>'+v+'</strong></div>').join('')
 let xy=t.map((v,i)=>[58+i*58,12+(M-v)*73/Math.max(.01,M-m)])
 by('laps').innerHTML=text(0,16,M.toFixed(2))+text(0,89,m.toFixed(2))+poly(xy,'#5fe4c2')+xy.map(([x,y],i)=>'<circle cx="'+x+'" cy="'+y+'" r="3" fill="#5fe4c2"><title>'+t[i].toFixed(3)+' s</title></circle>'+text(x-6,113,i+2)).join('')
 by('title').textContent=d.title+'  ·  第 '+d.lap+' 圈'
 let chart=''
 for(let j=0;j<4;j++){let y=14+72*j;chart+=text(0,y+26,['km/h','转向','油门','刹车'][j])+'<path d="M60 '+(y+(j===1?26:52))+'h760" stroke="#425265"/>'
 chart+=poly(d.points.map(p=>[60+p[0]*760,y+52-52*[p[1]/180,.5+p[2]*.5,p[3],p[4]][j]]),['#6dbafc','#e5be74','#5fe4c2','#ff8d85'][j])}
 by('line').innerHTML=chart+'<path id="bar" stroke="#fff" opacity=".6"/>'+[0,25,50,75,100].map(n=>text(50+7.6*n,306,n+'%')).join('')
 by('rows').innerHTML=d.rows.map(r=>'<tr>'+r.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')
 read()
}
function read(){
 const v=+by('cursor').value/1000
 const p=data[active].points.reduce((a,b)=>Math.abs(a[0]-v)<Math.abs(b[0]-v)?a:b)
 by('bar').setAttribute('d','M'+(60+p[0]*760)+' 8v278')
 by('reading').textContent=(p[0]*100).toFixed(1)+'%  ·  '+p[1].toFixed(1)+' km/h  ·  转向 '+p[2].toFixed(3)+'  ·  油门 '+Math.round(100*p[3])+'%  ·  刹车 '+Math.round(100*p[4])+'%'
}
by('cursor').oninput=read;by('line').onpointermove=e=>{const r=e.currentTarget.getBoundingClientRect();by('cursor').value=((e.clientX-r.left)/r.width*840-60)/.76;read()}
data.forEach((d,i)=>{const b=document.createElement('button');b.textContent=d.title;b.onclick=()=>show(i);by('tabs').appendChild(b)});show(0)
</script></html>"""
if __name__=="__main__":
    html=template.replace("DATA_HERE",json.dumps(compile_data(),ensure_ascii=False,separators=(',',':')))
    (ROOT/"AI-Driver-Laps.html").write_text(html,encoding='utf8')
