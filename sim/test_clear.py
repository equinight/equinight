"""Random books through clear(): limits respected, stock conserved, k never falls, price in band, and price agrees with a dumb bisection."""
import random, math
from sim import clear
r = random.Random(3); n = off = 0
for t in range(20000):
    x = r.uniform(500, 9000); s = r.uniform(20, 800); y = x * s; B = [(s * r.uniform(.9, 1.1), x * r.uniform(1e-5, .02)) for _ in range(r.randint(0, 12))]; A = [(s * r.uniform(.9, 1.1), x * r.uniform(1e-5, .02)) for _ in range(r.randint(0, 12))]
    if not B and not A: continue
    m = s * r.uniform(.95, 1.05); w = r.choice([.01, .05, .5]); lo, hi = m * (1 - w), m * (1 + w); p, rb, ra, net, tot = clear(B, A, x, y, lo, hi); n += 1
    b = sum(q for l, q in B if l >= p) * rb; a = sum(q for l, q in A if l <= p) * ra
    assert lo * (1 - 1e-12) <= p <= hi * (1 + 1e-12); assert 0 <= rb <= 1 + 1e-12 and 0 <= ra <= 1 + 1e-12
    assert abs(b - a - net) < 1e-9 * x; assert (x - net) * (y + net * p) >= x * y * (1 - 1e-12)
    ex = lambda q: sum(z for l, z in B if l >= q) - sum(z for l, z in A if l <= q) - (x - y / q) / 2
    L, H = s * .5, s * 2
    for _ in range(80):
        M = (L + H) / 2
        if ex(M) > 0: L = M
        else: H = M
    if abs(min(max(L, lo), hi) / p - 1) > 1e-7: off += 1
print("books", n, "price disagreements with bisection", off); assert off == 0
