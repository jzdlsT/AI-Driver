"""Compare the same signed bicycle/flat wall scenarios against a verified local release."""
from pathlib import Path
import csv
import os
from update_022 import package_files
import statistics
from test_driver import ROOT, execute


LEGACY = """
-- Equivalent of the three rays per bumper in AIDriver.lua at d10863a.
function D.scan(ray)
  local function axial(sign)
    local limit=10
    for k=-1,1 do
      local hit=ray(0,k*.72,sign,0,12)
      if hit>=0 then limit=math.min(limit,math.max(0,hit-1.95)) end
    end
    return limit
  end
  return axial(1),axial(-1)
end
"""

COMPARE = """
package.loaded.driver=D
compareBarrier=true
local run=dofile('test_recovery.lua')
local f=assert(io.open('../build/ai/'..scenario..'-'..version..'.csv','w'))
f:write('hz,side,angle,force,delay,result,seconds,gap_m\\n')
for _,scale in ipairs({1,.8,.6}) do
  local delay=scale==1 and 0 or .95
  local angles=scale==1 and {0,-20,20} or {0,-10,10,-25,25,-40,40}
  for _,hz in ipairs({30,60,144}) do
    for _,side in ipairs({1,-1}) do
      for _,angle in ipairs(angles) do
        local ok,t,gap=pcall(run,hz,side,angle,scale,delay,grade)
        local result='ok'
        if not ok then
          result=t:match('stranded') or t:match('contact') or t:match('timeout')
          assert(result,t)
          t,gap='',''
        end
        f:write(table.concat({hz,side,angle,scale,delay,result,t,gap},',')..'\\n')
      end
    end
  end
end
f:close()
"""


def benchmark(version, source, scenario, adapter=''):
    grade = '.25' if scenario == 'rise' else 'nil'
    execute(f"version='{version}'\nscenario='{scenario}'\ngrade={grade}\nlocal D=(function()\n{source}\nend)()\n"+adapter+COMPARE)
    with Path(f'../build/ai/{scenario}-{version}.csv').open(newline='') as f:
        rows = list(csv.DictReader(f))
    assert len(rows) == 102
    for scale in ('1', '0.8', '0.6'):
        subset = [r for r in rows if r['force'] == scale]
        good = [float(r['seconds']) for r in subset if r['result'] == 'ok']
        print(version, scale, f'{len(good)}/{len(subset)}',
              f'median {statistics.median(good):.2f}s' if good else 'no returns',
              {k:sum(r['result']==k for r in subset) for k in ('contact','stranded','timeout')})
    return rows


if __name__ == '__main__':
    os.chdir(ROOT)
    Path('../build/ai').mkdir(exist_ok=True, parents=True)
    old = package_files('0.2.1')['driver.lua'].decode('utf8')
    for scenario in ('barrier','rise'):
        print(scenario)
        before = benchmark('0.2.1', old, scenario, LEGACY)
        source = "package.path='./AIDriver/?.lua;'..package.path\n"+Path('AIDriver/driver.lua').read_text(encoding='utf8')
        after = benchmark('current', source, scenario)
        pairs = [(float(a['seconds']),float(b['seconds'])) for a,b in zip(before,after)
                 if a['result']==b['result']=='ok']
        if pairs:
            print('Matched successes',len(pairs),'median paired saving',
                  round(statistics.median(a-b for a,b in pairs),3),'s')
        if scenario=='barrier':
            assert all(r['result']=='ok' for r in after)
