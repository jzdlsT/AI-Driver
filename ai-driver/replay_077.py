"""Causal diagnostic of the Lua residuals on archived AD076 prediction streams.
No weights leave the interpreter. Each archive starts with a fresh model.
"""
import re
import sys
from pathlib import Path
from export_076 import run

PATTERN = re.compile(r'AD076 ms=([\d.]+) y=([-\d.]+) reg=([-\d.]+) rls=([-\d.]+) mlp=([-\d.]+) gru=([-\d.]+) live=([-\d.]+)')
PRELUDE = """
local M=require('./residual')
local m=M.new()
local q={}
local sums={0,0,0}
local maxes={{},{},{}}
local prev
local function batch(rows)
  for _,r in ipairs(rows) do
    local t,y=r[1],r[2]
    if not prev or math.abs(t-prev-100)>.1 then M.cut(m) q={} end
    prev=t
    local d=M.predict(m,t,{r[3],r[4],r[5],r[6],r[7]})
    q[#q+1]={d=d,y=y}
    if #q==3 then
      local a=table.remove(q,1)
      for i,v in ipairs({a.d.base,a.d.linear,a.d.net}) do
        local err=math.abs(a.y-v)
        sums[i]=sums[i]+err
        maxes[i][#maxes[i]+1]=err
      end
      assert(M.learn(m,a.d,t,a.y))
    end
  end
end
"""
POST = """
assert(m.n>0)
print(m.n)
for i,v in ipairs(sums) do
  table.sort(maxes[i])
  print(v/m.n,maxes[i][math.ceil(.95*m.n)])
end
"""


def replay(folder):
    code = [PRELUDE]
    for path in sorted(folder.glob('[0-9]*.log')):
        rows = []
        for match in PATTERN.finditer(path.read_text('utf8')):
            if match[7] != '-':
                rows.append('{' + ','.join(format(float(x),'.12g') for x in match.groups()) + '}')
        if rows:
            code.append('batch({' + ','.join(rows) + '})')
    # Each uninterrupted block loses its last two predictions. Their
    # outcome timestamps cannot be independently reconstructed here.
    print(folder.name[:15], 'matched N, live/linear/net MAE and P95')
    print(run('\n'.join(code + [POST])))


if __name__=='__main__':
    for archive in sys.argv[1:]:
        replay(Path(archive))
