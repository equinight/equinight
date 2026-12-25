"""Test data for the Solidity contracts: random books, one real night, and the exchange calendar. Files are plain 32-byte words."""
import json, random, sys, datetime as dt
from pathlib import Path
import sim, clear_int as ci
out = Path(__file__).parent.parent / "contracts/test/data"; r = random.Random(11); S = ci.SCALE
def save(name, words): (out / name).write_bytes(b"".join(int(w).to_bytes(32, "big") for w in words)); print(name, len(words), "words")

# 1. Books: ordinary ones, plus ties, one-sided books, tiny and huge pools.
W, worst, n = [], 0, 0
for t in range(1500):
    x = r.randrange(10 ** 18, 10 ** 22) if t % 5 else r.choice([10 ** 9, 10 ** 15, 10 ** 26, 2 ** 109]); usd = r.uniform(1, 900); y = max(1000, int(x * usd / 1e12)); spot = y * S // x
    k = r.choice([0, 1, 2, 5, 12, 50] if t % 7 else [50]); tick = [int(spot * r.uniform(.9, 1.1)) for _ in range(3)]
    O = [(r.choice(tick) if t % 3 == 0 else max(1, int(spot * r.uniform(.85, 1.15))), max(1, int(x * 10 ** r.uniform(-6, -1.2))), {0: r.random() < .5, 1: r.random() < .5, 2: True, 3: False}[t % 4]) for _ in range(k)]
    m = spot * r.uniform(.93, 1.07); w = r.choice([.01, .05, .2]); lo, hi = max(1, int(m * (1 - w))), int(m * (1 + w)); a = ci.clear(O, x, y, lo, hi)
    if x > 10 ** 17 and O: # the float simulator must agree
        f = sim.clear([(l / 1e18, q / 1e18) for l, q, b in O if b], [(l / 1e18, q / 1e18) for l, q, b in O if not b], x / 1e18, y / 1e6, lo / 1e18, hi / 1e18); worst = max(worst, abs(f[0] * 1e18 / a[0] - 1)); n += 1
    W += [k, x, y, lo, hi] + [z for o in O for z in o] + list(a)
print("price vs float simulator: worst relative difference", worst, "over", n, "books"); assert worst < 1e-9
save("books.bin", [1500] + W)

# 2. A real weekend through the whole contract: Tesla, 4 Dec 2026, real 15-minute prices, bots and retail as in the simulator.
N = next(z for z in sim.load() if z["s"] == "TSLA" and z["f"] == "2026-12-04"); g = N["real"][:]; f = .0027; x = 5e5 / N["p0"]; y = 5e5; m0 = N["p0"]
t0 = int(dt.datetime(2026, 12, 4, 16, tzinfo=sim.NY).timestamp()); W = [t0, int(x * 1e18), int(y * 1e6), len(g)]; rr = random.Random(5); total = 0
for m in g:
    v = m0 + .8 * (m - m0); lo, hi = v * .95, v * 1.05; B, A = [], []
    for _ in range(rr.choice([0, 1, 1, 2, 3])): u = rr.uniform(50, 900); buy = rr.random() < .5; (B if buy else A).append((m0 * (1.02 if buy else .98), u / m0))
    Q = sim.bots_size(x, y, v, 3, f, lo, hi); Q = Q[0]
    if Q > 0: B.append((v / (1 + f), Q))
    if Q < 0: A.append((v / (1 - f), -Q))
    W += [int(v * 1e18), len(B) + len(A)]
    for l, q in B: W += [1, int(q * 1e18), int(l * (1 + f) * 1e18) + 1]
    for l, q in A: W += [0, int(q * 1e18), int(l * (1 - f) * 1e18)]
    if B or A: p, rb, ra, net, vol = sim.clear(B, A, x, y, lo, hi); x -= net; y += net * p + f * p * vol
    total += len(B) + len(A); W += [int(x * 1e18), int(y * 1e6)]; m0 = m
save("night.bin", W); print("night: epochs", len(g), "orders", total)

# 3. Every main session the exchange calendar knows, and the dates that are special.
C = json.loads((Path(__file__).parent / "data/calendar.json").read_text()); day = lambda t: dt.datetime.fromtimestamp(t, sim.NY).date(); num = lambda d: (d - dt.date(1970, 1, 1)).days
have = {day(o): (o, c) for o, c in C}; first, last = min(have), max(have); hol, early, d = [], [], first
while d <= last:
    if d.weekday() < 5 and d not in have: hol.append(num(d))
    if d in have and (have[d][1] - have[d][0]) == 12600: early.append(num(d))
    d += dt.timedelta(1)
save("calendar.bin", [num(first), num(last), len(hol), *hol, len(early), *early, len(C), *[z for c in C for z in c]])
(out / "special-days.json").write_text(json.dumps(dict(holidays=hol, early=early))); print("sessions", len(C), "holidays", len(hol), "early closes", len(early))
