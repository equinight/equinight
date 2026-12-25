"""Golden vectors: the same prices and the same retail orders, answered by the Python reference. The JS engine must match."""
import json
from pathlib import Path
from sim import load, night, BASE
N = load(); pick = lambda s, f: next(n for n in N if n["s"] == s and n["f"] == f); S = sorted(N, key=lambda n: abs(n["op"] / n["p0"] - 1))
fair = dict(fee=.0027, quote=5e4); C = []
for n in (S[0], S[1], S[444], S[700], *S[-8:]): C.append((n, dict(fair, src="real" if "real" in n else "bridge")))
C += [(pick("NVDA", "2026-11-20"), dict(o)) for o in (dict(fair, bots=1), dict(fair, band=.01), dict(fair, band=.01, bots=1), dict(fee=0.), dict(fee=.003), dict(fair, turnover=0.), dict(fair, turnover=.3), dict(fair, bots=10), dict(fair, lag=1.), dict(fair, lag=0.))]
C += [(dict(s="FLAT", f="-", t="-", k="overnight", h=17.5, p0=100., op=100., path=[100.] * 17), dict(fair, turnover=0.)), (dict(s="CRASH", f="-", t="-", k="overnight", h=17.5, p0=100., op=20., path=[100. - 4.7 * i for i in range(17)]), dict(fair)), (dict(s="PENNY", f="-", t="-", k="overnight", h=17.5, p0=.004, op=.005, path=[.004 + .00005 * i for i in range(17)]), dict(fair))]
out = []
for i, (n, o) in enumerate(C):
    c = {**BASE, **o, "rec": 1}; r = {m: night(n, m, c, 500 + i) for m in ("amm", "batch", "auction")}; assert r["amm"]["flows"] == r["batch"]["flows"]
    out.append(dict(name=f"{n['s']} {n['f']} {o}", p0=n["p0"], g=r["amm"]["g"], flows=r["amm"]["flows"], cfg={k: c[k] for k in ("bots", "fee", "band", "lag", "quote")}, expect={m: {k: r[m][k] for k in ("lp", "bot", "cost", "rvol", "miss", "bid")} for m in r}))
Path(__file__).parent.parent.joinpath("test", "vectors.json").write_text(json.dumps(out)); print(len(out), "vectors")
