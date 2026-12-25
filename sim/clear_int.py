"""ClearingMath.sol in Python, integer for integer. Its answers are checked against the float simulator and a dumb search."""
SCALE = 10 ** 30
def pool_sells(x, y, p):
    up = -(-(y * SCALE) // p)
    if x >= up: return (x - up) // 2
    down = y * SCALE // p
    return -((down - x) // 2) if down > x else 0

def clear(orders, x, y, lo, hi):
    """orders = [(limit, qty, buy)]. Returns price, bidQty, bidFill, askQty, askFill."""
    net = lambda p: sum(q for l, q, b in orders if b and l >= p) - sum(q for l, q, b in orders if not b and l <= p)
    ok = [l for l, _, _ in orders if net(l) >= pool_sells(x, y, l)]; no = [l for l, _, _ in orders if net(l) < pool_sells(x, y, l)]
    below, above = max(ok, default=0), min(no, default=None)
    d = sum(q for l, q, b in orders if b and l > below) - sum(q for l, q, b in orders if not b and l <= below); left = x - 2 * d
    p = y * SCALE // left if left > 0 else (below if above is None else above)
    p = max(p, below); p = p if above is None else min(p, above); p = min(max(p, lo), hi)
    b = sum(q for l, q, f in orders if f and l >= p); a = sum(q for l, q, f in orders if not f and l <= p); s = pool_sells(x, y, p)
    return (p, b, min(b, a + s), a, min(a, b)) if s >= 0 else (p, b, min(b, a), a, min(a, b - s))
