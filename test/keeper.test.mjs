// The keeper must finish a round even when prices are missing. Runs the real keep() against a tiny fake chain.
import { test } from "node:test"; import assert from "node:assert/strict"; import { keep } from "../app/services/shared.mjs";
const run = async ({ now, price, pushFails, found = false }) => { const calls = [], V = { settled: 0n, queueLength: 1n, epochLength: 180n, queue: 10n, priceWait: 600n, MAX_AGE: 60n, ordersOf: [{}], firstAtOrAfter: [found, 0n, 0n] };
  const pub = { readContract: async ({ functionName: f }) => V[f], getBlock: async () => ({ timestamp: BigInt(now) }), simulateContract: async (c) => { if (c.functionName === "push" && pushFails) throw Error("MoveTooBig()"); return { request: c }; }, waitForTransactionReceipt: async () => ({ status: "success" }) }, wallet = { account: "0x1", writeContract: async (c) => { calls.push(c.functionName); return "0x"; } };
  const done = await keep({ pub, wallet, pool: "0x1", oracle: "0x2", price, log: () => {} }); return [done, calls.join()]; };
const END = 11 * 180, ok = async () => 200, none = async () => null, dead = async () => { throw Error("timeout"); };
test("a price in time is pushed, then settled", async () => assert.deepEqual(await run({ now: END + 2, price: ok }), [true, "push,settle"]));
test("a plain number works as a price too", async () => assert.deepEqual(await run({ now: END + 2, price: () => 200 }), [true, "push,settle"]));
test("no price yet: wait", async () => assert.deepEqual(await run({ now: END + 100, price: none }), [false, ""]));
test("price source down past the deadline: cancel", async () => { for (const price of [none, dead, ok]) assert.deepEqual(await run({ now: END + 661, price }), [true, "settle"]); });
test("a jump needs the owner, and the round still ends", async () => { assert.deepEqual(await run({ now: END + 5, price: ok, pushFails: true }), [false, ""]); assert.deepEqual(await run({ now: END + 661, price: ok, pushFails: true }), [true, "settle"]); });
test("before the end: nothing", async () => assert.deepEqual(await run({ now: END - 1, price: ok }), [false, ""]));
