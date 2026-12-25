"""Follow-up audit: the outliers, the time alignment, and real 15m candles for the most recent nights."""
import json, time, datetime as dt, urllib.request, statistics as st
from pathlib import Path
from zoneinfo import ZoneInfo
H = Path(__file__).parent / "data"; NY = ZoneInfo("America/New_York"); N = json.loads((H / "nights.json").read_text())
def hl(body):
    for i in range(4):
        try: return json.load(urllib.request.urlopen(urllib.request.Request("https://api.hyperliquid.xyz/info", json.dumps(body).encode(), {"content-type": "application/json"}), timeout=40))
        except Exception as e: err = e; time.sleep(1.5 * (i + 1))
    print("  failed", body.get("req", body), err)
print("largest gaps"); 
for n in sorted(N, key=lambda n: -abs(n["op"] / n["p0"] - 1))[:8]: print(" ", n["s"], n["f"], n["t"], n["k"], n["p0"], n["path"][0], n["path"][-1], n["op"], f"gap {n['op']/n['p0']-1:+.2%} basis0 {n['path'][0]/n['p0']-1:+.2%} basisOpen {n['path'][-1]/n['op']-1:+.2%}")
print("path-vs-close/open off by >5%:", [(n["s"], n["f"]) for n in N if abs(n["path"][-1] / n["op"] - 1) > .05 or abs(n["path"][0] / n["p0"] - 1) > .08])
u = hl({"type": "meta", "dex": "xyz"}); names = [a["name"] for a in u["universe"]]; print("index-like", [x for x in names if any(k in x for k in ("SP", "SPY", "QQQ", "XYZ100"))])
out = {}
for s in ["TSLA", "NVDA", "AAPL", "GOOGL", "AMZN", "META", "SPY"]:
    coins = ["xyz:" + s] if s != "SPY" else [c for c in names if c in ("xyz:SPY", "xyz:SP500")]
    for coin in coins:
        r = hl({"type": "candleSnapshot", "req": {"coin": coin, "interval": "1h", "startTime": int(dt.datetime(2026, 6, 20).timestamp() * 1000), "endTime": int(time.time() * 1000)}})
        if not r: continue
        cl = {c["t"] // 1000 + 3600: float(c["c"]) for c in r}; res = {}
        for sh in (-1, 0, 1):
            e = [abs(p / cl[k] - 1) * 1e4 for n in N if n["s"] == s for i, p in enumerate(n["path"]) if (k := int(dt.datetime(*map(int, n["f"].split("-")), 16, tzinfo=NY).timestamp()) + 3600 * (i + 1 + sh)) in cl]
            res[sh] = (len(e), round(st.median(e), 2) if e else None)
        print(coin, "bps median by hour shift", res)
        q = hl({"type": "candleSnapshot", "req": {"coin": coin, "interval": "15m", "startTime": int((time.time() - 52 * 86400) * 1000), "endTime": int(time.time() * 1000)}})
        if q: out[s] = [[c["t"] // 1000, float(c["o"]), float(c["h"]), float(c["l"]), float(c["c"]), float(c["v"])] for c in q]; print("   15m candles", len(q), "from", dt.datetime.fromtimestamp(q[0]["t"] / 1000, NY))
        time.sleep(.5)
(H / "hl15m.json").write_text(json.dumps(out)); print({k: len(v) for k, v in out.items()})
