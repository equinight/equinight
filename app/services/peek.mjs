// Prints the state of the practice chain. Run: node services/peek.mjs
import { createPublicClient, http } from "viem"; import { readFileSync } from "node:fs"; import { join } from "node:path"; import { artifact, ROOT } from "./shared.mjs";
const D = JSON.parse(readFileSync(join(ROOT, "app/src/lib/deployments.json")))[31337], c = createPublicClient({ transport: http("http://127.0.0.1:8546") }), r = (f, a = []) => c.readContract({ address: D.pool, abi: artifact("BatchPool").abi, functionName: f, args: a });
const b = await c.getBlock(); console.log("chain", new Date(Number(b.timestamp) * 1000).toISOString(), "block", b.number, "epoch", await r("currentEpoch"), "into", Number(b.timestamp) % 180, "queue", await r("queueLength"), "settled", await r("settled"), "spot", Number(await r("spot")) / 1e18);
for (let i = 0n; i < await r("queueLength"); i++) { const id = await r("queue", [i]); console.log(id, await r("epochs", [id]), (await r("ordersOf", [id])).length); }
