![Everyone gets the same price. Overnight orders for stock tokens, sealed and filled together.](docs/banner.jpg)

# Equinight

**Overnight orders for stock tokens, sealed, opened together and filled at one price.**

[Replay a real night](https://equinight.xyz/?replay) · [Trade with test money](https://equinight.xyz/trade/) · [Every result and assumption](docs/simulator.md)

> Testnet only. The tokens have no value and the contracts have not been audited by a third party. This is research, not financial advice. Built on Robinhood Chain, not affiliated with Robinhood.

## Why

Stock tokens trade while the main stock session is closed. When news breaks, an ordinary pool still quotes the old price, and the fastest bot takes the difference from the people who fund the pool. Here speed does not help: every order in a round gets the same price.

In our simulation of 889 stock nights, bots took $101 a night from an ordinary $1 million pool and $31 from this one. The pool's own gain is small, about $28 a night, and it disappears if about 8% of traders leave because of the wait. [The full result, including what beat us](docs/simulator.md).

## How a round works

1. **Seal.** A trader posts a hash of the order and a bond. The side, size and limit stay sealed until the reveal. A deposit made just before it is public and can hint at them, so deposit earlier or in round amounts.
2. **Open.** After the window closes, everyone opens their order. An order that stays sealed loses its bond to the pool.
3. **Settle.** The first outside price after the round sets a 5% band. All orders and the pool itself trade at one price inside it.

During the main session the pool works like an ordinary one. On the testnet a round takes 3 minutes; the simulation uses 15.

At a clearing price `p` the pool sells `(x - y/p) / 2` tokens, which never lowers `x * y`. The idea comes from [Canidio and Fritsch, "Arbitrageurs' profits, LVR, and sandwich attacks"](https://arxiv.org/abs/2307.02074).

## Try it

You need Node 24 and [Foundry](https://getfoundry.sh). Python 3.12 is only for the simulator.

```sh
npm install
forge test          # contracts: unit, fuzz, invariants, and 1,500 order books checked against Python
npm test            # replay engine and keeper
npm run replay      # what bots took on a few famous nights
npm run chain       # a private chain with the contracts, a keeper and three practice traders
```

## What is where

| Folder | What it holds |
|---|---|
| `contracts/src` | `BatchPool` (rounds and liquidity), `ClearingMath` (the one price), `SessionClock` (trading days), `OracleAdapter` (outside prices, checked against a Chainlink feed when one is set) |
| `sim` | The Python simulator and the reference the contracts are tested against |
| `engine` | The same replay in JavaScript, used on the website |
| `packages/equinight` | The replay as a small npm package |
| `app/services` | The keeper that reports prices and settles rounds, and the practice chain |

The website's own source is not in this repository.

## On the testnet

Robinhood Chain testnet, chain 46630.

| Contract | Address |
|---|---|
| Pool | [`0xD9E4088Ef1b124Ba4F749Ce053bd4Dc65Aa0a1f2`](https://explorer.testnet.chain.robinhood.com/address/0xD9E4088Ef1b124Ba4F749Ce053bd4Dc65Aa0a1f2) |
| Price adapter | [`0x8ed9eaDA78e3d693666555CDF78E2dB10Fb32BC9`](https://explorer.testnet.chain.robinhood.com/address/0x8ed9eaDA78e3d693666555CDF78E2dB10Fb32BC9) |
| Session clock | [`0xa0f8e3cd6929A7961BF7d37C16875Fd24eD22D1E`](https://explorer.testnet.chain.robinhood.com/address/0xa0f8e3cd6929A7961BF7d37C16875Fd24eD22D1E) |
| Test stock (mNVDA) | [`0x125C6A7F6b9d509b3A86eE257f28579bB3690348`](https://explorer.testnet.chain.robinhood.com/address/0x125C6A7F6b9d509b3A86eE257f28579bB3690348) |
| Test dollar (mUSD) | [`0xe71930Ec327245103AC316Aa2C2E43B8F3C15b07`](https://explorer.testnet.chain.robinhood.com/address/0xe71930Ec327245103AC316Aa2C2E43B8F3C15b07) |

## Before mainnet

Opening to everyone waits for a third-party audit, a legal check and a multisig owner. Anywhere except the testnet and a local chain, the pool only deploys with a fixed list of at most five wallets, hard caps of 20 stock tokens and 2,000 dollars, and a second price source as a guard. The keeper already takes the middle of five markets and needs three that agree. See [the internal review and known risks](docs/security-review.md) and [how to report a problem](SECURITY.md).

## Licence

[MIT](LICENSE). The night prices in `sim/data` keep [their own MIT licence](sim/data/LICENSE-welford.txt).
