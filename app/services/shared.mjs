// Shared by the local stack and the keeper: contract files, prices, and one keeper step.
import { readFileSync } from "node:fs"; import { join } from "node:path";
export const ROOT = process.env.EQUINIGHT_ROOT ?? join(import.meta.dirname, "..", "..");
export const artifact = (file, name = file) => { const j = JSON.parse(readFileSync(join(ROOT, "out", file + ".sol", name + ".json"))); return { abi: j.abi, bytecode: j.bytecode.object }; };
export const CONFIG = { epoch: 180, commitWindow: 120, priceWait: 600, feeBps: 27, swapFeeBps: 30, bandBps: 500, bondBps: 100, minOrder: 10_000_000n, capStock: 0n, capQuote: 0n };
export const usd18 = (p) => BigInt(Math.round(p * 1e6)) * 10n ** 12n;

/** Pushes the first price an ended epoch needs, then settles it. Safe to run again at any moment. */
export async function keep({ pub, wallet, pool, oracle, price, log = console.log }) {
  const P = artifact("BatchPool").abi, O = artifact("OracleAdapter").abi, read = (functionName, args = []) => pub.readContract({ address: pool, abi: P, functionName, args });
  const send = async (address, abi, functionName, args) => { const { request } = await pub.simulateContract({ address, abi, functionName, args, account: wallet.account }); const hash = await wallet.writeContract(request); const r = await pub.waitForTransactionReceipt({ hash }); if (r.status !== "success") throw Error(functionName + " reverted"); return r; };
  const [done, count, length] = await Promise.all([read("settled"), read("queueLength"), read("epochLength")]); if (done === count) return false;
  const id = await read("queue", [done]), end = (id + 1n) * length, now = (await pub.getBlock()).timestamp; if (now < end) return false;
  const orders = await read("ordersOf", [id]);
  if (orders.length) {
    const [found] = await pub.readContract({ address: oracle, abi: O, functionName: "firstAtOrAfter", args: [end] });
    // Past the deadline no price can count any more: settling then cancels the round and pays everyone back.
    const late = now > end + await read("priceWait") + await pub.readContract({ address: oracle, abi: O, functionName: "MAX_AGE" });
    if (!found && !late) { let p = null; try { p = await price(id); } catch (e) { log("price source failed:", e.message); } if (!p) { log("no price yet for epoch", id); return false; }
      try { await send(oracle, O, "push", [usd18(p), (await pub.getBlock()).timestamp]); } catch (e) { if (/MoveTooBig/.test(e.message)) { log("OWNER NEEDED: price", p, "is more than 20% away from the last one. Check it and push it yourself, or the round will be cancelled."); return false; } if (/FarFromGuard|GuardSilent/.test(e.message)) { log("the contract's own check refused price", p, "- the round cancels unless that changes"); return false; } throw e; } log("price", p, "for epoch", id); }
  }
  await send(pool, P, "settle", []); log("settled epoch", id, "with", orders.length, "orders"); return true;
}
