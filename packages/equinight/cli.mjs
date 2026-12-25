#!/usr/bin/env node
import { replay } from "./index.mjs";
const prices = process.argv.slice(2).flatMap((a) => a.split(",")).filter(Boolean).map(Number), usd = (v) => (v < 0 ? "-$" : "$") + Math.round(Math.abs(v)).toLocaleString("en-US");
if (prices.length < 2 || !prices.every((p) => Number.isFinite(p) && p > 0)) { console.error("Give the prices of one night, from the close to the open:\n  npx equinight 140 139.2 138.5 136"); process.exit(1); }
const r = replay(prices);
console.log(`Move ${(r.move * 100).toFixed(2)}% in a simulated $1 million pool\nBots take from an ordinary pool   ${usd(r.ordinary.bots)}\nBots take with one price for all  ${usd(r.onePrice.bots)}\nThe pool ends ${usd(Math.abs(r.poolGain))} ${r.poolGain < 0 ? "worse" : "better"} off with one price`);
