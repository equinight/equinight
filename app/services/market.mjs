// The outside price of one NVIDIA stock token, day and night: the middle of five separate markets, times the token's own
// multiplier (dividends and splits change how much of a share one token stands for). No agreement means no price, and a
// round without a price is cancelled with everyone's money back. That is always better than a wrong price.
const get = async (url, body) => { const r = await fetch(url, { signal: AbortSignal.timeout(6000), ...(body && { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) }) }); if (!r.ok) throw Error("HTTP " + r.status); return r.json(); };
const mid = (b, a) => +b > 0 && +a >= +b && +a / +b < 1.005 ? (+b + +a) / 2 : NaN;
const fresh = (ms) => { if (!(Math.abs(Date.now() - Number(ms)) < 30000)) throw Error("old quote"); };
export const SOURCES = {
  hyperliquid: async () => +(await get("https://api.hyperliquid.xyz/info", { type: "allMids", dex: "xyz" }))["xyz:NVDA"],
  binance: async () => { const t = await get("https://fapi.binance.com/fapi/v1/ticker/bookTicker?symbol=NVDAUSDT"); fresh(t.time); return mid(t.bidPrice, t.askPrice); },
  bybit: async () => { const j = await get("https://api.bybit.com/v5/market/tickers?category=linear&symbol=NVDAUSDT"), t = j.result.list[0]; fresh(j.time); return mid(t.bid1Price, t.ask1Price); },
  okx: async () => { const t = (await get("https://www.okx.com/api/v5/market/ticker?instId=NVDA-USDT-SWAP")).data[0]; fresh(t.ts); return mid(t.bidPx, t.askPx); },
  bitget: async () => { const t = (await get("https://api.bitget.com/api/v2/mix/market/ticker?productType=USDT-FUTURES&symbol=NVDAUSDT")).data[0]; fresh(t.ts); return mid(t.bidPr, t.askPr); },
};
export const NEED = 3, APART = .005;
/** The median of the quotes, if at least NEED of them sit within APART of it and they are the majority. Otherwise null. */
export function agree(quotes) {
  const ok = quotes.filter((p) => Number.isFinite(p) && p > 0).sort((a, b) => a - b), n = ok.length; if (n < NEED) return null;
  const m = n % 2 ? ok[n >> 1] : (ok[n / 2 - 1] + ok[n / 2]) / 2, near = ok.filter((p) => Math.abs(p / m - 1) <= APART).length;
  return near >= NEED && near * 2 > n ? m : null;
}
export async function sharePrice(log = () => {}, sources = SOURCES) {
  const names = Object.keys(sources), r = await Promise.allSettled(names.map(async (n) => sources[n]())), quotes = r.map((x) => x.status === "fulfilled" ? x.value : NaN), p = agree(quotes);
  if (p === null) log("markets don't agree:", names.map((n, i) => n + " " + (Number.isFinite(quotes[i]) ? quotes[i] : "none")).join(", ")); return p;
}
