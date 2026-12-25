"""Kill-test simulator: ordinary AMM vs 15-minute batch vs sealed-bid auction, on real closed-market prices.

Pool rule in a batch: the pool sells d = (x - y/p)/2 at the single clearing price p (FM-AMM, arXiv 2307.02074).
That is the x=sqrt(k/p), y=sqrt(k p) curve with cash that balances: k rises after every trade, never falls.
Bots: n identical arbitrageurs choosing size strategically (Cournot), so few bots means a worse price for LPs.
"""
import json, math, random, statistics as st, sys, datetime as dt
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from zoneinfo import ZoneInfo
H = Path(__file__).parent / "data"; NY = ZoneInfo("America/New_York"); TVL = 1e6; FEE = .003; MINP = 1.0
BASE = dict(bots=3, turnover=.10, leave=0., fee=.003, band=.05, lag=.2, vol=1., src="bridge", quote=0., leak=0.)

def load():
    N = json.loads((H / "nights.json").read_text()); f = H / "hl15m.json"
    R = {s: {c[0] + 900: c[4] for c in v} for s, v in json.loads(f.read_text()).items()} if f.exists() else {}
    for n in N:
        t0 = int(dt.datetime(*map(int, n["f"].split("-")), 16, tzinfo=NY).timestamp()); r = R.get(n["s"], {})
        pts = [r.get(t0 + 900 * i) for i in range(1, int(n["h"] * 4))]
        if r and all(pts):
            sc = n["path"][0] / pts[3] if n["s"] == "SPY" else 1     # SP500 index perp, rescaled to SPY
            n["real"] = [p * sc for p in pts]
    return N

def grid(n, src, vol, rng):
    if src == "real": return n["real"] + [n["op"]]
    a = [n["p0"]] + n["path"]; r = [math.log(b / c) for b, c in zip(a[2:], a[1:])]; sd = vol * math.sqrt(sum(x * x for x in r) / len(r)); out = []
    for i in range(1, len(a)):                                       # Brownian bridge between hourly prints
        l0, l1, w = math.log(a[i - 1]), math.log(a[i]), 0
        for j in range(1, 4): 
            left = (5 - j) / 4; cur = l0 if j == 1 else math.log(out[-1])
            out.append(math.exp(cur + (l1 - cur) / (4 * left) + rng.gauss(0, sd / 2) * math.sqrt((left - .25) / left)))
        out.append(a[i])
    return out + [math.exp((math.log(a[-1]) + math.log(n["op"])) / 2), n["op"]]

def arb(x, y, m, fee=FEE):
    """Most profitable single trade against x*y=k with the fee taken on the way in."""
    k, g, s = x * y, 1 - fee, y / x
    if s * g > m: net = math.sqrt(k * g / m) - x; pay = net / g; out = y - k / (x + net); return x + pay, y - out, out - pay * m
    if s < m * g: net = math.sqrt(k * m * g) - y; pay = net / g; out = x - k / (y + net); return x - out, y + pay, out * m - pay
    return x, y, 0.

def swap(x, y, usd, buy, m):
    """Retail trade against the pool. Returns new reserves, execution cost against the outside price."""
    if buy: out = x - x * y / (y + usd * (1 - FEE)); return x - out, y + usd, usd - out * m
    q = usd / m; out = y - x * y / (x + q * (1 - FEE)); return x + q, y - out, q * m - out

def bots_size(x, y, v, n, fee, lo, hi):
    """Total stock n strategic bots trade (+ buy, - sell) given outside value v and the oracle band."""
    s = y / x
    if v / (1 + fee) > s: e, sg = v / (1 + fee), 1; top = (x - y / e) / 2; floor = max(0, (x - y / lo) / 2) if lo < e else 0
    elif v / (1 - fee) < s: e, sg = v / (1 - fee), -1; top = (y / e - x) / 2; floor = max(0, (y / hi - x) / 2) if hi > e else 0
    else: return 0., 0
    while n:
        a, b = 0., top
        for _ in range(40):
            q = (a + b) / 2; p = y / (x - 2 * sg * q)
            if sg * (e - p) - q / n * 2 * p * p / y > 0: a = q
            else: b = q
        q = max(a, floor); p = min(max(y / (x - 2 * sg * q), lo), hi)
        if q * sg * (e - p) / n > MINP: return sg * q, n             # each bot must clear its own cost
        n -= 1
    return 0., 0

def clear(B, A, x, y, lo, hi):
    """Uniform price for limit orders [(limit, qty)] plus the pool. Demand steps down, supply rises: one crossing."""
    pool = lambda p: (x - y / p) / 2
    ex = lambda p: sum(q for l, q in B if l >= p) - sum(q for l, q in A if l <= p) - pool(p)
    pts = sorted({l for l, _ in B} | {l for l, _ in A}); L, Hh = 1e-9, None
    for l in pts:
        if ex(l) >= 0: L = l
        else: Hh = l; break
    # inside (L, Hh) the order set is constant, so pool(p) = D has a closed form; otherwise the price sits on a limit
    mid = (L + Hh) / 2 if Hh else (L * 2 if pts and L > 1e-8 else y / x)
    D = sum(q for l, q in B if l >= mid) - sum(q for l, q in A if l <= mid); p = y / (x - 2 * D) if x > 2 * D else (Hh or L)
    p = min(max(p, L), Hh or math.inf); p = min(max(p, lo), hi)
    b = sum(q for l, q in B if l >= p); a = sum(q for l, q in A if l <= p); s = pool(p)
    if s >= 0: fb = min(b, a + s); fa = min(a, b); net = fb - fa
    else: fa = min(a, b - s); fb = min(b, a); net = fb - fa
    return p, (fb / b if b else 0), (fa / a if a else 0), net, fb + fa

def night(n, mode, c, seed):
    rng = random.Random(seed); g = grid(n, c["src"], c["vol"], rng); x, y = TVL / 2 / n["p0"], TVL / 2; m0 = n["p0"]
    R = dict(bot=0., cost=0., rvol=0., miss=0., bid=0., steps=[]); per = c["turnover"] * TVL / len(g); wait = []
    for i, m in enumerate(g):
        b0 = R["bot"]
        flow = []; left = per * (1 - (c["leave"] if mode == "batch" else 0)) * rng.expovariate(1)
        while left > 20: u = min(left, 300 * math.exp(rng.gauss(0, 1.1))); flow.append((u, rng.random() < .5)); left -= u
        if c.get("rec"): R.setdefault("flows", []).append(flow); R["g"] = g
        v = m0 + (1 - c["lag"]) * (m - m0)
        if mode == "batch":
            lo, hi = v * (1 - c["band"]), v * (1 + c["band"]); f = c["fee"]; Q, _ = bots_size(x, y, v, c["bots"], f, lo, hi); B, A = [], []
            for u, buy in flow: (B if buy else A).append((m0 * (1.02 if buy else .98), u / m0))
            if Q > 0: B.append((v / (1 + f), Q))
            if Q < 0: A.append((v / (1 - f), -Q))
            bb = [B[-1]] if Q > 0 else []; ba = [A[-1]] if Q < 0 else []
            if c["quote"] and flow:                                  # bots also stand ready on both sides, 5 bps off fair
                z = c["quote"] / v; bb.append((v / (1 + f) * .9995, z)); ba.append((v / (1 - f) * 1.0005, z)); B.append(bb[-1]); A.append(ba[-1])
            if B or A:
                p, rb, ra, net, tot = clear(B, A, x, y, lo, hi); k = x * y; x -= net; y += net * p
                assert x * y >= k * (1 - 1e-12), (k, x * y); y += f * p * tot
                for u, buy in flow:
                    q = u / m0; r = (rb if m0 * 1.02 >= p else 0) if buy else (ra if m0 * .98 <= p else 0); R["miss"] += u * (1 - r); R["rvol"] += u * r
                    R["cost"] += q * r * ((p * (1 + f) - m0) if buy else (m0 - p * (1 - f)))
                R["bot"] += sum(q for l, q in bb if l >= p) * rb * (m - p * (1 + f)) + sum(q for l, q in ba if l <= p) * ra * (p * (1 - f) - m)
        elif mode == "hybrid":                                       # small trades instant at 0.30%, size only through the batch
            for u, buy in flow: x, y, k = swap(x, y, u, buy, m0); R["cost"] += k; R["rvol"] += u
            if c["leak"]:                                            # a bot eats the shared instant allowance first
                a, b, pr = arb(x, y, m); d = abs(b - y)
                if pr > MINP:
                    if d <= c["leak"]: x, y = a, b; R["bot"] += pr
                    else: x, y, k = swap(x, y, c["leak"], b > y, m); R["bot"] -= k
            lo, hi, f = v * (1 - c["band"]), v * (1 + c["band"]), c["fee"]; Q, _ = bots_size(x, y, v, c["bots"], f, lo, hi)
            if Q:
                p, rb, ra, net, tot = clear([(v / (1 + f), Q)] if Q > 0 else [], [(v / (1 - f), -Q)] if Q < 0 else [], x, y, lo, hi)
                x -= net; y += net * p + f * p * tot; R["bot"] += net * (m - p) - f * p * tot
        else:
            for u, buy in flow: x, y, k = swap(x, y, u, buy, m0); R["cost"] += k; R["rvol"] += u
            a, b, pr = arb(x, y, m); cut = max(.6, (c["bots"] - 1) / c["bots"]) if mode == "auction" else 0
            if pr * (1 - cut) > MINP: x, y = a, b; R["bid"] += pr * cut; R["bot"] += pr * (1 - cut)
        m0 = m; R["steps"].append(R["bot"] - b0)
    a, b, pr = arb(x, y, n["op"])
    if pr > MINP: x, y = a, b; R["bot"] += pr                        # same finish line for all three
    R["lp"] = x * n["op"] + y + R["bid"] - (TVL / 2 / n["p0"] * n["op"] + TVL / 2); return R

def run(a):
    name, over, nights, modes = (*a, ("amm", "batch", "auction"))[:4]; c = {**BASE, **over}; N = [n for n in nights if c["src"] == "bridge" or "real" in n]; out = {}
    for mode in modes: out[mode] = [night(n, mode, c, 1000 + i) for i, n in enumerate(N)]
    return name, c, [(n["s"], n["f"], n["k"]) for n in N], out

def summ(name, meta, o, pick=lambda m: True):
    I = [i for i, m in enumerate(meta) if pick(m)]; r = [f"{name:<30}{len(I):>4}"]
    for mode in ("amm", "batch", "auction"):
        v = [o[mode][i] for i in I]; rv = sum(z["rvol"] for z in v)
        r.append(f"{sum(z['lp'] for z in v)/len(v):>8.0f}{sum(z['bot'] for z in v)/len(v):>7.0f}{(sum(z['cost'] for z in v)/rv*1e4 if rv else 0):>6.1f}")
    days = sorted({meta[i][1] for i in I}); D = {d: 0. for d in days}; C = {d: 0 for d in days}
    for i in I: D[meta[i][1]] += o["batch"][i]["lp"] - o["amm"][i]["lp"]; C[meta[i][1]] += 1
    rng = random.Random(7); bs = sorted(sum(D[d] for d in s) / sum(C[d] for d in s) for s in ([rng.choice(days) for _ in days] for _ in range(1000)))
    win = sum(o["batch"][i]["lp"] > o["amm"][i]["lp"] for i in I) / len(I)
    return " |".join(r) + f" | {sum(D.values())/len(I):>+6.0f} [{bs[25]:+.0f},{bs[974]:+.0f}] {win:.0%}"

if __name__ == "__main__":
    # self checks: monopolist earns half of the AMM arbitrage (paper, sec. 6); many bots drive it to about zero
    x, y, m = 5000., 500000., 104.; one = (y + m * x) / 2 - math.sqrt(x * y * m); q, _ = bots_size(x, y, m, 1, 0, 1e-9, 1e9); p = y / (x - 2 * q)
    assert abs(q * (m - p) / one - 1) < 1e-6, (q * (m - p), one); assert abs(arb(x, y, m, 0)[2] / (2 * one) - 1) < 1e-9
    N = load(); print("nights", len(N), "| with complete real 15m candles", sum("real" in n for n in N))
    S = [("BASE 3 bots, 10% retail", {}), ("REAL 15m candles", dict(src="real"))] + [(f"bots={b}", dict(bots=b)) for b in (1, 2, 5, 10)]
    S += [(f"retail turnover {t:.0%}", dict(turnover=t)) for t in (0, .03, .3)] + [(f"{l:.0%} of retail leaves", dict(leave=l)) for l in (.3, .6, .9)]
    S += [("batch fee 0", dict(fee=0.)), ("batch fee 0.10%", dict(fee=.001)), ("band 1%", dict(band=.01)), ("band 1%, 1 bot", dict(band=.01, bots=1)), ("no band, 1 bot", dict(band=.9, bots=1)), ("bots fully informed", dict(lag=0.)), ("bots a full epoch late", dict(lag=1.)), ("path noise x0.5", dict(vol=.5)), ("path noise x1.5", dict(vol=1.5)), ("WORST: 1 bot, 60% leave", dict(bots=1, leave=.6))]
    print("LP = $ vs simply holding, per $1M pool per night (+ is good). bot = $ per night. bps = retail cost vs outside price\n" + f"{'scenario':<30}   n |{'AMM LP':>8}{'bot':>7}{'bps':>6} |{'BATCH LP':>8}{'bot':>7}{'bps':>6} |{'AUCT LP':>8}{'bot':>7}{'bps':>6} | batch-AMM [95% CI by date] wins")
    res = {}
    with ProcessPoolExecutor(8) as ex:
        # AMM and auction ignore the batch settings, so identical runs are computed once and shared
        dep = dict(amm=("turnover", "vol", "src", "lag"), auction=("turnover", "vol", "src", "lag", "bots"), batch=tuple(BASE)); fut = {}
        key = lambda over, m: (m, *({**BASE, **over}[k] for k in dep[m] if not (k == "lag" and m != "batch")))
        for _, over in S:
            for m in dep:
                if key(over, m) not in fut: fut[key(over, m)] = ex.submit(run, ("", over, N, (m,)))
        for name, over in S:
            got = {m: fut[key(over, m)].result() for m in dep}; c, meta = got["batch"][1], got["batch"][2]; o = {m: got[m][3][m] for m in dep}
            print(summ(name, meta, o), flush=True); res[name] = dict(cfg=c, modes={k: {q: sum(z[q] for z in v) / len(v) for q in ("lp", "bot", "cost", "rvol", "miss")} for k, v in o.items()})
            if name[:4] in ("BASE", "REAL"):
                print(summ("   overnight", meta, o, lambda m: m[2] == "overnight")); print(summ("   weekend", meta, o, lambda m: m[2] == "weekend")); print(summ("   without NVDA +33% weekend", meta, o, lambda m: m[:2] != ("NVDA", "2026-11-20"))); print(summ("   since 23h trading (Dec 6)", meta, o, lambda m: m[1] >= "2026-12-07"))
    (Path(__file__).parent / "results.json").write_text(json.dumps(res, indent=1))
