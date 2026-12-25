"""Direct check at matched retail cost, and the hybrid: instant lane for small trades, batch for size."""
import json, os, random
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from sim import load, run
from fair import agg
J = [("AMM + auction, 3 bots", {}, ("amm", "auction")), ("auction, 1 bot", dict(bots=1), ("auction",)), ("full batch fee .27% quoting", dict(fee=.0027, quote=5e4), ("batch",)), ("  same, 10% retail leaves", dict(fee=.0027, quote=5e4, leave=.1), ("batch",)),
     ("hybrid 3 bots", {}, ("hybrid",)), ("hybrid 1 bot", dict(bots=1), ("hybrid",)), ("hybrid 5 bots", dict(bots=5), ("hybrid",)), ("hybrid 3 bots, bot eats $1,250/epoch", dict(leak=1250), ("hybrid",)), ("hybrid 3 bots, bot eats $5,000/epoch", dict(leak=5000), ("hybrid",)),
     ("REAL 15m candles", dict(src="real"), ("amm", "auction", "hybrid"))]
if __name__ == "__main__":
    N = load(); out = {}; keep = {}
    with ProcessPoolExecutor(min(8, max(1, os.cpu_count() - 2))) as ex:
        for name, c, meta, o in ex.map(run, [(a, b, N, m) for a, b, m in J]):
            for k, v in o.items():
                a = agg(v); out[f"{name} [{k}]"] = a; keep[name, k] = (meta, v); print(f"{name+' ['+k+']':<52} LP {a['lp']:>6.0f}  bot {a['bot']:>5.0f}  retail {a['bps']:>5.1f} bps", flush=True)
    def diff(A, B):
        (m, a), (_, b) = keep[A], keep[B]; D = {}
        for i, x in enumerate(m): D.setdefault(x[1], []).append(a[i]["lp"] - b[i]["lp"])
        d = list(D); r = random.Random(7); bs = sorted(sum(sum(D[k]) for k in s) / sum(len(D[k]) for k in s) for s in ([r.choice(d) for _ in d] for _ in range(1000))); t = [z for v in D.values() for z in v]
        print(f"{A[0].strip()} [{A[1]}] minus {B[1]}: {sum(t)/len(t):+.0f} [{bs[25]:+.0f}, {bs[974]:+.0f}] better on {sum(z > 0 for z in t)/len(t):.0%}")
    a = ("AMM + auction, 3 bots", "amm"); z = ("AMM + auction, 3 bots", "auction"); q = "REAL 15m candles"
    for x in (("full batch fee .27% quoting", "batch"), ("  same, 10% retail leaves", "batch"), ("hybrid 3 bots", "hybrid"), ("hybrid 1 bot", "hybrid"), ("hybrid 3 bots, bot eats $5,000/epoch", "hybrid"), z): diff(x, a)
    diff(("hybrid 3 bots", "hybrid"), z); diff((q, "hybrid"), (q, "amm")); diff((q, "hybrid"), (q, "auction"))
    (Path(__file__).parent / "hybrid.json").write_text(json.dumps(out, indent=1))
