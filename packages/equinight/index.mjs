import { answer } from "./engine.mjs";
export { clear } from "./engine.mjs";

/** Replays one night in a $1 million pool. prices: the last price before the close, then every step until the open. */
export function replay(prices, { runs = 40, seed = "equinight", ...options } = {}) {
  if (!Array.isArray(prices) || prices.length < 2 || !prices.every((p) => Number.isFinite(p) && p > 0)) throw new TypeError("prices must be two or more numbers above zero");
  if (!Number.isInteger(runs) || runs < 1 || runs > 10000) throw new RangeError("runs must be a whole number from 1 to 10000");
  const r = answer({ s: String(seed), f: "", p0: prices[0], g: prices.slice(1) }, options, runs), of = ({ bot, botRange, lp, lpRange, retailBps }) => ({ bots: bot, botsRange: botRange, pool: lp, poolRange: lpRange, traderCostBps: retailBps });
  return { move: r.gap, ordinary: of(r.modes.amm), onePrice: of(r.modes.batch), auction: of(r.modes.auction), poolGain: r.lpGain, poolGainRange: r.lpGainRange };
}
