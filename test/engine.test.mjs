import test from "node:test"; import assert from "node:assert/strict"; import { readFileSync } from "node:fs";
import { night, clear, rng, answer, retail, MODES } from "../engine/replay.mjs";
const V = JSON.parse(readFileSync(new URL("./vectors.json", import.meta.url)));
for (const v of V) test("matches Python: " + v.name, () => { for (const m of MODES) { const r = night(v, m, v.cfg); for (const [k, e] of Object.entries(v.expect[m])) assert.ok(Math.abs(r[k] - e) <= 1e-6 * Math.max(1, Math.abs(e)), `${m}.${k}: ${r[k]} vs ${e}`); } });
test("5,000 random books: limits, band, conservation, k", () => { const r = rng(1), u = (a, b) => a + (b - a) * r();
  for (let i = 0; i < 5000; i++) { const x = u(500, 9000), s = u(20, 800), y = x * s, mk = () => Array.from({ length: Math.floor(r() * 12) }, () => [s * u(0.9, 1.1), x * u(1e-5, 0.02)]), B = mk(), A = mk(); if (!B.length && !A.length) continue;
    const m = s * u(0.95, 1.05), lo = m * 0.97, hi = m * 1.03, c = clear(B, A, x, y, lo, hi), b = B.filter((o) => o[0] >= c.p).reduce((t, o) => t + o[1], 0) * c.rb, a = A.filter((o) => o[0] <= c.p).reduce((t, o) => t + o[1], 0) * c.ra;
    assert.ok(c.p >= lo * (1 - 1e-12) && c.p <= hi * (1 + 1e-12)); assert.ok(Math.abs(b - a - c.net) < 1e-9 * x); assert.ok((x - c.net) * (y + c.net * c.p) >= x * y * (1 - 1e-12)); } });
test("same night, same answer", () => { const n = { s: "A", f: "1", p0: 100, g: [101, 102, 103] }; assert.deepEqual(answer(n), answer(n)); assert.deepEqual(retail(5, 0.1, 9), retail(5, 0.1, 9)); });
