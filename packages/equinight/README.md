# equinight

When an exchange closes, stock tokens keep trading. An ordinary liquidity pool only learns the new price when someone trades against it, and the fastest bot keeps the difference. This package replays one night both ways: an ordinary pool, and a pool where every order in a round fills at one price.

No dependencies. Node 18 or newer, or any bundler.

```
npx equinight 140 139.2 138.5 136
```

```js
import { replay } from "equinight";

// The last price before the close, then every step until the open.
const night = replay([140, 139.2, 138.5, 136]);

night.ordinary.bots; // dollars bots took from an ordinary pool
night.onePrice.bots; // dollars they took with one price for everyone
night.poolGain;      // what the one-price pool made more, can be negative
```

`replay(prices, options)` also takes `runs`, `seed`, `bots`, `turnover`, `fee`, `band`, `lag` and `quote`. The types say what each one does. The same input always gives the same answer.

`clear(buys, sells, x, y, lo, hi)` finds the one price for a list of limit orders and a constant-product pool.

## What it doesn't tell you

- The pool is always $1 million and the orders of ordinary traders are made up. Only the prices you pass in are real.
- The one-price pool earns a little more on average, not every night. In our own 889 nights the gain disappears if about 8% of traders leave because of the wait.
- It is a simulation, not a forecast and not financial advice.

Try it on real nights at [equinight.xyz](https://equinight.xyz/?replay). Contracts, simulator and known risks are [on GitHub](https://github.com/equinight/equinight).

MIT. Not affiliated with Robinhood.
