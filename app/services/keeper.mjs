// The keeper. CHAIN=4663 runs the mainnet pilot: prices and settling only, it never holds or trades tokens there. Reports the outside price an ended round needs and settles it, keeps the price history fresh, and
// during the main session trades the pool back to the real price, so a quiet test market doesn't go stale.
// Its key is made on the server on first start, stays in KEEPER_FILE there, and holds only a little test ETH and test tokens.
import { readFileSync, writeFileSync, existsSync } from "node:fs"; import { createPublicClient, createWalletClient, formatEther, http } from "viem"; import { generatePrivateKey, privateKeyToAccount } from "viem/accounts"; import { robinhood, robinhoodTestnet } from "viem/chains"; import { artifact, keep, usd18 } from "./shared.mjs"; import { sharePrice } from "./market.mjs";
const file = process.env.KEEPER_FILE, where = process.env.DEPLOYMENTS; if (!file || !where) { console.error("Set KEEPER_FILE and DEPLOYMENTS."); process.exit(1); }
if (!existsSync(file)) writeFileSync(file, generatePrivateKey(), { mode: 0o600, flag: "wx" }); const account = privateKeyToAccount(readFileSync(file, "utf8").trim()); console.log("keeper address", account.address); if (process.argv.includes("--address")) process.exit();
const real = process.env.CHAIN === "4663", chain = real ? robinhood : robinhoodTestnet, D = JSON.parse(readFileSync(where))[chain.id]; if (!D) { console.error("No deployment on", chain.name, "yet."); process.exit(1); }
const transport = http(process.env.RPC, { retryCount: 2, timeout: 10000 }), pub = createPublicClient({ chain, transport, pollingInterval: 1000 }), wallet = createWalletClient({ account, chain, transport }), wait = (ms) => new Promise((r) => setTimeout(r, ms));
const P = artifact("BatchPool").abi, O = artifact("OracleAdapter").abi, K = artifact("SessionClock").abi, T = artifact("MockToken", "MockUSDC").abi, read = (address, abi, functionName, args) => pub.readContract({ address, abi, functionName, args });
// One token stands for a changing number of shares, so the share price is multiplied by the token's own multiplier. Test tokens have none.
const MUL = [{ type: "function", name: "uiMultiplier", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] }];
const price = async () => { const [p, m] = await Promise.all([sharePrice(console.log), real ? read(D.stock, MUL, "uiMultiplier") : 10n ** 18n]); return p && p * Number(m) / 1e18; };
const send = async (address, abi, functionName, args) => { const { request } = await pub.simulateContract({ address, abi, functionName, args, account }); const r = await pub.waitForTransactionReceipt({ hash: await wallet.writeContract(request) }); if (r.status !== "success") throw Error(functionName + " reverted"); };

/** A price at least every six hours, so the 20% limit is always measured from something recent. */
async function fresh() { const [, at] = await read(D.oracle, O, "latest"), now = (await pub.getBlock()).timestamp; if (now < at + 21600n) return; const p = await price(); if (!p) return; await send(D.oracle, O, "push", [usd18(p), (await pub.getBlock()).timestamp]); console.log("fresh price", p); }
/** Main session only, once the pool is more than half a percent away. Uses the keeper's own test tokens. */
async function align() {
  if (real) return; if (!(await read(D.clock, K, "isMainOpen")) || (await read(D.pool, P, "settled")) !== (await read(D.pool, P, "queueLength"))) return; const p = await price(); if (!p) return;
  const [x, y] = (await Promise.all([read(D.pool, P, "reserveStock"), read(D.pool, P, "reserveQuote")])).map(Number), spot = y / 1e6 / (x / 1e18); if (Math.abs(p / spot - 1) < .005) return;
  for (const t of [D.stock, D.quote]) { const have = await read(t, T, "balanceOf", [account.address]); if (have === 0n) continue; if (await read(t, T, "allowance", [account.address, D.pool]) < have) await send(t, T, "approve", [D.pool, 2n ** 256n - 1n]); await send(D.pool, P, "deposit", t === D.stock ? [have, 0n] : [0n, have]); }
  const buy = p > spot, mine = await read(D.pool, P, "accounts", [account.address]), want = BigInt(Math.floor(buy ? y * (Math.sqrt(p / spot) - 1) : x * (Math.sqrt(spot / p) - 1))), has = mine[buy ? 1 : 0], amount = want < has ? want : has; if (amount === 0n) { console.log("OWNER NEEDED: out of test", buy ? "dollars" : "stock"); return; }
  await send(D.pool, P, "swap", [buy, amount, 1n, (await pub.getBlock()).timestamp + 120n]); console.log("pool moved from", spot.toFixed(2), "towards", p);
}
if (process.argv.includes("--check")) { console.log("price now", await price(), "ETH", formatEther(await pub.getBalance({ address: account.address })), "reporter ok", (await read(D.oracle, O, "reporter")) === account.address); process.exit(); }
if (await pub.getChainId() !== chain.id) { console.error("The RPC is on another chain."); process.exit(1); }
let slow = 0; for (;;) {
  try { await keep({ pub, wallet, pool: D.pool, oracle: D.oracle, price }); if (Date.now() > slow) { slow = Date.now() + 300000; await fresh(); await align(); const gas = await pub.getBalance({ address: account.address }); if (gas < 3n * 10n ** 14n) console.log("OWNER NEEDED: ETH for fees is low,", formatEther(gas)); } }
  catch (e) { console.log("retry:", (e.shortMessage ?? e.message).slice(0, 200)); } await wait(4000);
}
