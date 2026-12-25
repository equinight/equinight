// Typical-night figures for the page copy. Run after the data or the engine changes; the page reads web/data/typical.json.
import { readFileSync, writeFileSync } from "node:fs"; import { answer } from "./replay.mjs";
const S = ["AAPL", "AMZN", "GOOGL", "META", "NVDA", "SPY", "TSLA"], W = new URL("../web/data/", import.meta.url), a = S.flatMap((s) => JSON.parse(readFileSync(new URL(s + ".json", W)))).map((n) => answer(n));
const med = (m) => a.map((x) => x.modes[m].bot).sort((p, q) => p - q)[a.length >> 1], out = { nights: a.length, amm: Math.round(med("amm")), batch: Math.round(med("batch")) }; writeFileSync(new URL("typical.json", W), JSON.stringify(out)); console.log(out);
