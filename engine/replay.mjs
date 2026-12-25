// Replays one closed-market night in a $1M constant-product pool, three ways. Mirrors sim/sim.py; test/engine.test.mjs holds them equal.
export const TVL = 1e6, AMM_FEE = 0.003, MIN_PROFIT = 1;
export const DEFAULTS = { bots: 3, turnover: 0.1, fee: 0.0027, band: 0.05, lag: 0.2, quote: 5e4 };
export const MODES = ["amm", "batch", "auction"];

// Best single trade against x*y=k at outside price m, fee taken on the way in.
function arb(x, y, m) {
  const k = x * y, g = 1 - AMM_FEE, s = y / x;
  if (s * g > m) { const net = Math.sqrt(k * g / m) - x, pay = net / g, out = y - k / (x + net); return [x + pay, y - out, out - pay * m]; }
  if (s < m * g) { const net = Math.sqrt(k * m * g) - y, pay = net / g, out = x - k / (y + net); return [x - out, y + pay, out * m - pay]; }
  return [x, y, 0];
}
function swap(x, y, usd, buy, m) {
  if (buy) { const out = x - x * y / (y + usd * (1 - AMM_FEE)); return [x - out, y + usd, usd - out * m]; }
  const q = usd / m, out = y - x * y / (x + q * (1 - AMM_FEE)); return [x + q, y - out, q * m - out];
}
// Stock that n self-interested bots trade in one batch (+ buy, - sell), each shading its size.
function botSize(x, y, v, n, fee, lo, hi) {
  const s = y / x; let e, sg, top, floor;
  if (v / (1 + fee) > s) { e = v / (1 + fee); sg = 1; top = (x - y / e) / 2; floor = lo < e ? Math.max(0, (x - y / lo) / 2) : 0; }
  else if (v / (1 - fee) < s) { e = v / (1 - fee); sg = -1; top = (y / e - x) / 2; floor = hi > e ? Math.max(0, (y / hi - x) / 2) : 0; }
  else return 0;
  for (; n; n--) {
    let a = 0, b = top;
    for (let i = 0; i < 40; i++) { const q = (a + b) / 2, p = y / (x - 2 * sg * q); if (sg * (e - p) - q / n * 2 * p * p / y > 0) a = q; else b = q; }
    const q = Math.max(a, floor), p = Math.min(Math.max(y / (x - 2 * sg * q), lo), hi);
    if (q * sg * (e - p) / n > MIN_PROFIT) return sg * q;
  }
  return 0;
}
const sum = (o, ok) => { let t = 0; for (const [l, q] of o) if (ok(l)) t += q; return t; };
// One price for every limit order [limit, qty] and the pool. The pool sells (x - y/p)/2 at p, so x*y never falls.
export function clear(B, A, x, y, lo, hi) {
  const pool = (p) => (x - y / p) / 2, ex = (p) => sum(B, (l) => l >= p) - sum(A, (l) => l <= p) - pool(p);
  const pts = [...new Set([...B, ...A].map((o) => o[0]))].sort((a, b) => a - b); let L = 1e-9, H = null;
  for (const l of pts) if (ex(l) >= 0) L = l; else { H = l; break; }
  const mid = H ? (L + H) / 2 : pts.length && L > 1e-8 ? L * 2 : y / x, D = sum(B, (l) => l >= mid) - sum(A, (l) => l <= mid);
  let p = x > 2 * D ? y / (x - 2 * D) : H ?? L;
  p = Math.min(Math.max(p, L), H ?? Infinity); p = Math.min(Math.max(p, lo), hi);
  const b = sum(B, (l) => l >= p), a = sum(A, (l) => l <= p), s = pool(p); let fb, fa;
  if (s >= 0) { fb = Math.min(b, a + s); fa = Math.min(a, b); } else { fa = Math.min(a, b - s); fb = Math.min(b, a); }
  return { p, rb: b ? fb / b : 0, ra: a ? fa / a : 0, net: fb - fa, vol: fb + fa };
}

// g: outside price every 15 minutes, ending at the opening price. flows: per step, [[usd, isBuy], ...].
export function night({ p0, g, flows }, mode, cfg = {}, trace = false) {
  const c = { ...DEFAULTS, ...cfg }, last = g.at(-1); let x = TVL / 2 / p0, y = TVL / 2, m0 = p0;
  const R = { bot: 0, cost: 0, rvol: 0, miss: 0, bid: 0 }, steps = [];
  g.forEach((m, i) => {
    const flow = flows[i], v = m0 + (1 - c.lag) * (m - m0), b0 = R.bot; let price = null;
    if (mode === "batch") {
      const lo = v * (1 - c.band), hi = v * (1 + c.band), f = c.fee, Q = botSize(x, y, v, c.bots, f, lo, hi), B = [], A = [], bb = [], ba = [];
      for (const [u, buy] of flow) (buy ? B : A).push([m0 * (buy ? 1.02 : 0.98), u / m0]);
      if (Q > 0) bb.push([v / (1 + f), Q]); if (Q < 0) ba.push([v / (1 - f), -Q]);
      if (c.quote && flow.length) { const z = c.quote / v; bb.push([v / (1 + f) * 0.9995, z]); ba.push([v / (1 - f) * 1.0005, z]); }
      B.push(...bb); A.push(...ba);
      if (B.length || A.length) {
        const { p, rb, ra, net, vol } = clear(B, A, x, y, lo, hi); price = p; x -= net; y += net * p + f * p * vol;
        for (const [u, buy] of flow) {
          const q = u / m0, r = buy ? (m0 * 1.02 >= p ? rb : 0) : m0 * 0.98 <= p ? ra : 0; R.miss += u * (1 - r); R.rvol += u * r;
          R.cost += q * r * (buy ? p * (1 + f) - m0 : m0 - p * (1 - f));
        }
        R.bot += sum(bb, (l) => l >= p) * rb * (m - p * (1 + f)) + sum(ba, (l) => l <= p) * ra * (p * (1 - f) - m);
      }
    } else {
      for (const [u, buy] of flow) { const s = swap(x, y, u, buy, m0); x = s[0]; y = s[1]; R.cost += s[2]; R.rvol += u; }
      const [a, b, pr] = arb(x, y, m), cut = mode === "auction" ? Math.max(0.6, (c.bots - 1) / c.bots) : 0;
      if (pr * (1 - cut) > MIN_PROFIT) { x = a; y = b; R.bid += pr * cut; R.bot += pr * (1 - cut); }
    }
    m0 = m; if (trace) steps.push({ m, pool: y / x, price, bot: R.bot, take: R.bot - b0, lp: x * m + y + R.bid - (TVL / 2 / p0 * m + TVL / 2) });
  });
  const [a, b, pr] = arb(x, y, last); if (pr > MIN_PROFIT) { x = a; y = b; R.bot += pr; }
  R.lp = x * last + y + R.bid - (TVL / 2 / p0 * last + TVL / 2); return trace ? { ...R, steps } : R;
}

// Small seeded generator, so a shared link always replays the same made-up retail orders.
export function rng(seed) { let a = seed >>> 0; return () => { a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }
export function retail(steps, turnover, seed) {
  const r = rng(seed), per = turnover * TVL / steps, gauss = () => Math.sqrt(-2 * Math.log(1 - r())) * Math.cos(2 * Math.PI * r());
  return Array.from({ length: steps }, () => { const f = []; let left = -per * Math.log(1 - r()); while (left > 20) { const u = Math.min(left, 300 * Math.exp(1.1 * gauss())); f.push([u, r() < 0.5]); left -= u; } return f; });
}
const seedOf = (s) => { let h = 2166136261; for (const c of s) h = Math.imul(h ^ c.charCodeAt(0), 16777619); return h >>> 0; };

// The product's one question: what did bots take that night, and what would the batch have left them?
// Retail orders are invented, so the answer is an average over many made-up nights with the 10-90% range.
export function answer(n, cfg = {}, runs = 40) {
  const c = { ...DEFAULTS, ...cfg }, base = seedOf(n.s + n.f), acc = Object.fromEntries(MODES.map((m) => [m, []]));
  for (let i = 0; i < runs; i++) { const flows = retail(n.g.length, c.turnover, base + i * 7919); for (const m of MODES) acc[m].push(night({ p0: n.p0, g: n.g, flows }, m, c)); }
  const out = { s: n.s, f: n.f, t: n.t, kind: n.k, measured: !!n.real, gap: n.g.at(-1) / n.p0 - 1, modes: {} };
  for (const m of MODES) { const col = (k) => acc[m].map((r) => r[k]).sort((a, b) => a - b), av = (k) => acc[m].reduce((t, r) => t + r[k], 0) / runs, q = (k) => [col(k)[Math.floor(runs * 0.1)], col(k)[Math.ceil(runs * 0.9) - 1]];
    out.modes[m] = { bot: av("bot"), botRange: q("bot"), lp: av("lp"), lpRange: q("lp"), retailBps: av("rvol") ? av("cost") / av("rvol") * 1e4 : 0 }; }
  const d = acc.batch.map((r, i) => r.lp - acc.amm[i].lp).sort((a, b) => a - b);
  out.lpGain = d.reduce((a, b) => a + b, 0) / runs; out.lpGainRange = [d[Math.floor(runs * 0.1)], d[Math.ceil(runs * 0.9) - 1]]; return out;
}
