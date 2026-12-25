"""LP result per night when 0-20% of traders leave because of the wait. Same settings as the page: fee 0.27%, pool also quotes $50k."""
import json
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from sim import load, run
if __name__ == "__main__":
    N = load(); L = [0, .05, .1, .15, .2]; J = [("amm", {}, N, ("amm",))] + [(str(l), dict(fee=.0027, quote=5e4, leave=l), N, ("batch",)) for l in L]; out = {}
    with ProcessPoolExecutor(3) as ex:
        for name, c, meta, o in ex.map(run, J):
            for k, v in o.items(): out[name] = dict(lp=round(sum(z["lp"] for z in v) / len(v), 1), bot=round(sum(z["bot"] for z in v) / len(v), 1))
    print(out); (Path(__file__).parent.parent / "web/data/leave.json").write_text(json.dumps(out))
