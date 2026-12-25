# What the simulator found

Question: for liquidity providers, is one price every 15 minutes better than an ordinary pool outside the main session?

**Yes, by a little, and the gain is gone if about 8% of traders leave because of the wait.**

A $1 million pool, trading worth 10% of the pool per night, three bots. Pool earns = dollars per night compared with simply holding the tokens.

| Kind of pool | Pool earns | Bots take | Cost to traders |
|---|---|---|---|
| Ordinary pool, 0.30% fee | +326 | 101 | 45.0 bps |
| One price, 0.30% fee | +489 | 69 | 58.4 bps |
| **One price, same cost to traders as the ordinary pool** | **+354** | **31** | **44.5 bps** |
| The same, 10% of traders gone | +318 | 28 | 44.2 bps |
| Sealed bids for the right to trade first | +390 | 37 | 45.0 bps |

Against the ordinary pool, with a 95% interval from resampling dates: +28 [+24, +33], and with 10% of traders gone -8 [-13, -2]. The sealed-bid pool did better than ours: +64 [+59, +69].

## Easy to misread
- The +489 row looks like a big win. Most of it is paid by traders, who pay 13.4 bps more, not by bots.
- Without traders, both pools are nearly the same: +4 [+2, +7].
- The sealed-bid pool is simulated under perfect conditions: the reference price is always right and bots always pay at least 60%.

## Limits
- 651 of the 889 nights only have hourly prices. Their 15-minute points are filled in at random between the hours; 238 nights use real 15-minute candles.
- 889 nights are 127 dates times 7 stocks, so there is far less independent evidence than 889 suggests.
- Trading volume, order sizes and the number of bots are assumptions.
- Pools spread over the full price range. Real ones are often concentrated.
- Not simulated: walking away at reveal, trading moving elsewhere, network fees.

## Data
- `sim/data/nights.json`: 889 nights of 7 stocks, 22 June to 21 December 2026. MIT licence, see `sim/data/LICENSE-welford.txt`.
- `sim/data/hl15m.json`: 15-minute candles from Hyperliquid's public API.
