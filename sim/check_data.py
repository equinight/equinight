"""Audit the price dataset: shape, gaps, calendar, and an independent check against Hyperliquid candles."""
import json, sys, time, datetime as dt, urllib.request, collections, statistics as st
from pathlib import Path
from zoneinfo import ZoneInfo
H = Path(__file__).parent / "data"; NY = ZoneInfo("America/New_York")
N = json.loads((H / "nights.json").read_text()); C = json.loads((H / "calendar.json").read_text())
print("nights", len(N), dict(collections.Counter(n["s"] for n in N)), dict(collections.Counter(n["k"] for n in N)))
print("range", min(n["f"] for n in N), max(n["t"] for n in N), "keys", set(map(lambda n: tuple(n), N)))
print("dupes", len(N) - len({(n["s"], n["f"]) for n in N}), "bad", sum(1 for n in N if min([n["p0"], n["op"], *n["path"]]) <= 0))
print("len(path)-int(h):", collections.Counter(len(n["path"]) - int(n["h"]) for n in N))
g = [abs(n["op"] / n["p0"] - 1) * 100 for n in N]
print("abs gap % median/mean/p95/max", [round(x, 2) for x in (st.median(g), st.mean(g), sorted(g)[int(.95 * len(g))], max(g))])
b = [abs(n["path"][-1] / n["op"] - 1) * 1e4 for n in N]; a = [abs(n["path"][0] / n["p0"] - 1) * 1e4 for n in N]
print("bps median: first perp vs close", round(st.median(a), 1), "| last perp vs open", round(st.median(b), 1))
for d in sorted({n["f"] for n in N}):
    c = {n["s"] for n in N if n["f"] == d}
    if len(c) != 7: print("missing on", d, sorted({n["s"] for n in N} - c))
print("calendar", dt.datetime.fromtimestamp(C[0][0], NY), "->", dt.datetime.fromtimestamp(C[-1][1], NY), len(C), "days")
errs = []
for s in sorted({n["s"] for n in N}):
    q = json.dumps({"type": "candleSnapshot", "req": {"coin": "xyz:" + s, "interval": "1h", "startTime": int(dt.datetime(2026, 6, 20).timestamp() * 1000), "endTime": int(time.time() * 1000)}}).encode()
    r = json.load(urllib.request.urlopen(urllib.request.Request("https://api.hyperliquid.xyz/info", q, {"content-type": "application/json"}), timeout=40))
    cl = {c["T"] // 1000 + 1: float(c["c"]) for c in r}; op = {c["t"] // 1000: float(c["o"]) for c in r}
    e = []; miss = 0
    for n in N:
        if n["s"] != s: continue
        y, m, d = map(int, n["f"].split("-")); t0 = int(dt.datetime(y, m, d, 16, tzinfo=NY).timestamp())
        for i, p in enumerate(n["path"]):
            t = t0 + 3600 * (i + 1); x = [v for v in (cl.get(t), op.get(t), cl.get(t - 3600)) if v]
            if not x: miss += 1; continue
            e.append(min(abs(p / v - 1) * 1e4 for v in x))
    errs += e; print(s, "candles", len(r), "points", len(e), "missing", miss, "median bps", round(st.median(e), 2) if e else None, "p99", round(sorted(e)[int(.99 * len(e))], 1) if e else None); time.sleep(.4)
print("ALL points", len(errs), "within 5bps", f"{sum(x < 5 for x in errs) / len(errs):.1%}")
