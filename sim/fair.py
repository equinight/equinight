"""Fair comparison: hold the retail trader's cost equal to the ordinary AMM, then ask who gains. Batch-only runs reuse one AMM run per volume."""
import json, os
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from sim import load, run
def agg(v, I=None):
    v = v if I is None else [v[i] for i in I]; n = len(v); rv = sum(z["rvol"] for z in v)
    return dict(lp=sum(z["lp"] for z in v) / n, bot=sum(z["bot"] for z in v) / n, bps=sum(z["cost"] for z in v) / rv * 1e4 if rv else 0)
if __name__ == "__main__":
    N = load(); J = [(f"AMM/{t}", dict(turnover=t), N, ("amm", "auction")) for t in (.03, .1, .3)]
    J += [(f"batch t={t} fee={f:.2%} quote={q/1e3:.0f}k leave={l:.0%}", dict(turnover=t, fee=f, quote=q, leave=l), N, ("batch",)) for t, f, q, l in
          [(.1, .001, 0, 0), (.1, .0015, 0, 0), (.1, .002, 0, 0), (.1, .0015, 5e4, 0), (.1, .002, 5e4, 0), (.1, .002, 5e4, .1), (.1, .002, 5e4, .2), (.03, .002, 5e4, 0), (.3, .0015, 5e4, 0), (.3, .002, 5e4, 0)]]
    out = {}
    with ProcessPoolExecutor(min(8, max(1, os.cpu_count() - 2))) as ex:
        for name, c, meta, o in ex.map(run, J):
            for k, v in o.items(): a = agg(v); out[f"{name} {k}"] = a; print(f"{name+' '+k:<52} LP {a['lp']:>6.0f}  bot {a['bot']:>5.0f}  retail {a['bps']:>5.1f} bps", flush=True)
            if name == "AMM/0.1":
                S = {}; W = {"after-hours 16-20": 0, "overnight 20-04": 0, "pre-market 04-09:30": 0}
                I = [i for i, m in enumerate(meta) if m[2] == "overnight"]
                for i in I:
                    s = o["amm"][i]["steps"]
                    for j, b in enumerate(s): h = 16 + (j + 1) / 4; W["after-hours 16-20" if h <= 20 else "overnight 20-04" if h <= 28 else "pre-market 04-09:30"] += b / len(I)
                print("  bot profit by session, weeknights, $/night:", {k: round(v, 1) for k, v in W.items()}); out["sessions"] = W
    (Path(__file__).parent / "fair.json").write_text(json.dumps(out, indent=1))
