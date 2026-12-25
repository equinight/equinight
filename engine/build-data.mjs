// nights.json + Hyperliquid 15-minute candles -> one small file per stock. Nights without candles are straight lines between hourly prints.
import { readFileSync, writeFileSync } from "node:fs";
const D = new URL("../sim/data/", import.meta.url), W = new URL("../web/data/", import.meta.url), J = (f) => JSON.parse(readFileSync(new URL(f, D)));
const N = J("nights.json"), H = J("hl15m.json"), at = Object.fromEntries(Object.entries(H).map(([s, v]) => [s, new Map(v.map((c) => [c[0] + 900, c[4]]))]));
const fmt = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "2-digit", hourCycle: "h23" });
const close = (d) => { for (const h of [20, 21]) { const t = Date.parse(`${d}T${h}:00:00Z`); if (+fmt.format(t) === 16) return t / 1000; } throw Error(d); };
const by = {}; let real = 0; const r = (v) => +v.toPrecision(6);
for (const n of N) {
  const t0 = close(n.f), len = Math.floor(n.h * 4); let g = []; for (let i = 1; i < len; i++) g.push(at[n.s]?.get(t0 + 900 * i));
  const ok = g.every(Boolean);
  if (ok) { real++; const k = n.s === "SPY" ? n.path[0] / g[3] : 1; g = g.map((p) => r(p * k)); }
  else { const a = [n.p0, ...n.path]; g = []; for (let i = 1; i < a.length; i++) for (let j = 1; j <= 4; j++) g.push(r(a[i - 1] * (a[i] / a[i - 1]) ** (j / 4))); g.push(r(Math.sqrt(a.at(-1) * n.op))); }
  (by[n.s] ??= []).push({ s: n.s, f: n.f, t: n.t, k: n.k, t0, p0: n.p0, real: ok ? 1 : 0, g: [...g, n.op] });
}
for (const [s, v] of Object.entries(by)) writeFileSync(new URL(`${s}.json`, W), JSON.stringify(v)); console.log("nights", N.length, "with real candles", real);
