// Everything needed to try the app on this computer: a private chain, the contracts, a price keeper and a few practice traders.
// Run: npm run chain. Nothing here touches a real network. Accounts are Foundry's public test accounts.
import { spawn } from "node:child_process"; import { readFileSync, writeFileSync, mkdirSync } from "node:fs"; import { join } from "node:path"; import { homedir } from "node:os";
import { createPublicClient, createWalletClient, http, parseUnits, keccak256, toHex, defineChain } from "viem"; import { ROOT, artifact, CONFIG, keep, usd18 } from "./shared.mjs";
const PORT = 8546, START = 1795257000, chain = defineChain({ id: 31337, name: "Local practice chain", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [`http://127.0.0.1:${PORT}`] } } });
// START is Saturday 21 Nov 2026 10:30 UTC: the market is shut for the weekend, so batches are running.
const anvil = spawn(join(homedir(), ".foundry", "bin", process.platform === "win32" ? "anvil.exe" : "anvil"), ["--port", PORT, "--timestamp", START, "--block-time", "1", "--prune-history", "60", "--silent", "--host", "127.0.0.1"], { stdio: "inherit" });
const stop = () => { anvil.kill(); process.exit(); }; process.on("SIGINT", stop); process.on("SIGTERM", stop); anvil.on("exit", () => process.exit());
const pub = createPublicClient({ chain, transport: http(), pollingInterval: 300 }), wait = (ms) => new Promise((r) => setTimeout(r, ms));
for (let i = 0; ; i++) { try { await pub.getBlockNumber(); break; } catch (e) { if (i > 40) throw e; await wait(250); } }
const accounts = await pub.request({ method: "eth_accounts" }), W = accounts.map((account) => createWalletClient({ account, chain, transport: http() })), [owner] = W;
const mined = async (hash) => { const r = await pub.waitForTransactionReceipt({ hash }); if (r.status !== "success") throw Error("reverted " + hash); return r; };
const deploy = async (file, args, name = file) => (await mined(await owner.deployContract({ ...artifact(file, name), args }))).contractAddress;
const call = async (w, address, file, functionName, args, name = file) => { const { request } = await pub.simulateContract({ address, abi: artifact(file, name).abi, functionName, args, account: w.account }); return mined(await w.writeContract(request)); };

const night = JSON.parse(readFileSync(join(ROOT, "web/data/NVDA.json"))).find((n) => n.f === "2026-11-20"), path = [night.p0, ...night.g];
const stock = await deploy("MockToken", [accounts[0], parseUnits("1000000", 18)], "MockStock"), quote = await deploy("MockToken", [accounts[0], parseUnits("100000000", 6)], "MockUSDC");
const clock = await deploy("SessionClock", [accounts[0]]), oracle = await deploy("OracleAdapter", [accounts[0], accounts[0], "0x0000000000000000000000000000000000000000", "0x0000000000000000000000000000000000000000"]), pool = await deploy("BatchPool", [stock, quote, clock, oracle, CONFIG, accounts[0], []]);
const special = JSON.parse(readFileSync(join(ROOT, "contracts/test/data/special-days.json"))); await call(owner, clock, "SessionClock", "setDays", [special.holidays.map(BigInt), 1]); await call(owner, clock, "SessionClock", "setDays", [special.early.map(BigInt), 2]);
const block = Number((await pub.getBlock()).number), file = join(ROOT, "app/src/lib/deployments.json"), all = JSON.parse(readFileSync(file)); all[31337] = { pool, oracle, clock, stock, quote, block: 0 }; writeFileSync(file, JSON.stringify(all, null, 2) + "\n");
const MAX = 2n ** 256n - 1n, fund = async (w, s, q) => { if (w !== owner) { await call(owner, stock, "MockToken", "transfer", [w.account.address, s], "MockStock"); await call(owner, quote, "MockToken", "transfer", [w.account.address, q], "MockUSDC"); } await call(w, stock, "MockToken", "approve", [pool, MAX], "MockStock"); await call(w, quote, "MockToken", "approve", [pool, MAX], "MockUSDC"); await call(w, pool, "BatchPool", "deposit", [s, q]); };
await fund(owner, usd18(5e5 / night.p0), parseUnits("500000", 6)); await call(owner, pool, "BatchPool", "addLiquidity", [usd18(5e5 / night.p0), parseUnits("500000", 6), 0n]);
const traders = W.slice(1, 4); for (const w of traders) await fund(w, parseUnits("2000", 18), parseUnits("400000", 6)); await call(owner, oracle, "OracleAdapter", "push", [usd18(night.p0), (await pub.getBlock()).timestamp]);
console.log(`Local chain ready on http://127.0.0.1:${PORT}, pool ${pool}, block ${block}. Prices replay NVIDIA's weekend of 20 Nov 2026, one 15-minute step per epoch.`);

// The keeper and the practice traders. Prices walk through a real weekend; the traders are made up.
const first = BigInt(Math.floor(START / CONFIG.epoch)), at = (id) => path[Math.min(path.length - 1, Math.max(0, Number(id - first)))]; let sealed = null; const P = artifact("BatchPool").abi;
for (;;) {
  try {
    const now = (await pub.getBlock()).timestamp, id = now / 180n, into = now % 180n, read = (functionName, args) => pub.readContract({ address: pool, abi: P, functionName, args });
    if (into < 100n && sealed?.id !== id && !(await pub.readContract({ address: clock, abi: artifact("SessionClock").abi, functionName: "overlaps", args: [id * 180n, id * 180n + 180n] }))) {
      const list = []; for (const [i, w] of traders.entries()) { const spot = Number(await read("spot", [])) / 1e18, fair = at(id), arb = i === 0, buy = arb ? fair > spot : Math.random() < .5, off = arb ? 1 : buy ? 1.02 : .98, value = arb ? Math.max(200, Math.min(40000, Math.abs(fair / spot - 1) * 25e4)) : 150 + Math.random() * 2500; const limit = usd18((arb ? fair : spot) * off), qty = usd18(value / spot), salt = keccak256(toHex(Math.random() + "" + i)); const seal = await read("sealOf", [id, w.account.address, buy, qty, limit, salt]); await call(w, pool, "BatchPool", "commit", [id, seal, parseUnits("500", 6), usd18(spot * 1.2)]); list.push([w, [buy, qty, limit, salt]]); }
      sealed = { id, list };
    }
    if (into >= 122n && sealed?.id === id && sealed.list.length) for (const [w, a] of sealed.list.splice(0)) await call(w, pool, "BatchPool", "reveal", a);
    await keep({ pub, wallet: owner, pool, oracle, price: (id) => at(id + 1n) });
  } catch (e) { console.log("retry:", e.functionName ?? "", (e.details ?? e.shortMessage ?? e.message).slice(0, 200)); }
  await wait(2000);
}
