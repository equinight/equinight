# Internal security review

Done on 25 and 26 December 2026 by reading, testing and separate AI-assisted reads. This is **not** a third-party audit. Outside the testnet the pool only deploys as a pilot: at most five listed wallets and hard caps of 20 stock tokens and 2,000 dollars.

## Found and fixed in the contracts

| Problem | What could happen | Fix | Test |
|---|---|---|---|
| A commit that landed late was taken into the next round | The bond was certain to be lost | `commit` names its round, late ones are refused | `test_LateCommitIsRefused` |
| Order size was measured with the pool price at reveal | A price move could make an order impossible to open | The measuring price is fixed at the first commit, with a `maxPrice` from the trader | `test_PriceMove*` |
| 50 tiny orders could fill a round for free | Nobody else could trade | A bond at least 10% bigger replaces the smallest, which is refunded at once | `test_TinyBondsCannotBlockARound` |
| Big bonds could take a whole round and come back whole | Same, plus a profit from the quiet round | In a full round, 10% of every bond goes to the pool | `test_FullRoundIsNotFree` |
| The 20% price limit could be passed in small steps | The price could be walked away quickly | The limit is measured from an anchor that moves at most once an hour | `test_ReporterCannotWalkPastTheCap` |
| No prices while orders kept coming | Liquidity providers were locked in | New rounds wait when the queue is more than two rounds late | `test_LiquidityReopensWithoutPrices` |
| A pool everyone had left kept a meaningless price | The next provider could lose a lot | The first deposit is at least $1,000 and $100 per side stays for good | `test_EmptiedPoolKeepsItsPrice` |
| The stock's issuer burning tokens inside the pool during a round | Buyers were still charged for tokens that were gone | The round is cancelled when the pool holds less than it owes, and nothing new comes in | `Pilot.t.sol` |
| A price wait shorter than a queue of rounds needs | Rounds could be cancelled although a price came | The constructor refuses such settings | `Pilot.t.sol` |
| Ordinary swaps kept running while the issuer paused its own price | Trades at a price nobody stood behind | Swaps stop too | `Pilot.t.sol` |

## Known risks

1. One reporter supplies the outside price. It takes the middle of five markets and needs three that agree, and a pilot also refuses anything more than 10% from Chainlink. In our tests a false price does not lower the pool's x*y, but it can spoil or cancel a round. A real move of more than 10% while Chainlink rests cancels rounds as well.
2. One key owns the contracts. It can pause new orders, replace the reporter and change holidays.
3. A trader can decide not to open an order and pay the bond, about 1% of the largest size it allows.
4. If the chain stops during the opening window, bonds of that round are lost.
5. The issuer of the real NVIDIA token can pause it, block an address, burn balances and change its code. The pool stops taking orders when tokens are missing, but it cannot bring them back, and then the first to withdraw is served first.
6. Someone with enough money can still take a whole round. It costs 10% of their bonds every time.
7. Tokens sent straight to the pool address, instead of through `deposit`, are lost. There is no rescue function.
8. A bond lost while nobody but the locked first deposit holds liquidity stays in the pool for good.
9. If the issuer ships a stock token whose `balanceOf` answers with empty data, rounds can't settle and money inside the pool is stuck until that is repaired. Free balances of the other token still come out.
10. After a price jump of about a third, the reporter alone can't report any more and the owner has to. Rounds cancel with money back until then.
11. A trader who opens last has seen the orders opened before, and can choose to lose the bond instead of opening.
12. A deposit made just before sealing is public and can hint at the order.
13. No third-party audit.
