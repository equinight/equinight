export interface Options {
  /** Made-up trading nights to average over. Default 40. */
  runs?: number;
  /** The same seed always gives the same made-up orders. */
  seed?: string;
  /** Competing bots. Default 3. */
  bots?: number;
  /** Trading by ordinary people, as a share of the pool per night. Default 0.1. */
  turnover?: number;
  /** Fee of the one-price pool. Default 0.0027. */
  fee?: number;
  /** How far the one price may be from the outside price. Default 0.05. */
  band?: number;
  /** How far behind the bots' view of the price is, 0 to 1. Default 0.2. */
  lag?: number;
  /** Dollars a bot quotes on each side of a round that has orders. Default 50000. */
  quote?: number;
}
export interface Outcome {
  /** Dollars the bots took, and the 10 to 90% range over the runs. */
  bots: number;
  botsRange: [number, number];
  /** Dollars the pool made or lost against holding, and its range. */
  pool: number;
  poolRange: [number, number];
  /** What ordinary traders paid, in hundredths of a percent. */
  traderCostBps: number;
}
export interface Night {
  /** Move from the close to the open: 0.02 is +2%. */
  move: number;
  ordinary: Outcome;
  onePrice: Outcome;
  auction: Outcome;
  /** Dollars the one-price pool made more than the ordinary one. */
  poolGain: number;
  poolGainRange: [number, number];
}
/** Replays one night in a $1 million pool. prices: the last price before the close, then every step until the open. */
export function replay(prices: number[], options?: Options): Night;
/** One price for every limit order [limit, quantity] and a pool with x stock and y dollars, kept between lo and hi. */
export function clear(buys: [number, number][], sells: [number, number][], x: number, y: number, lo: number, hi: number): { p: number; rb: number; ra: number; net: number; vol: number };
