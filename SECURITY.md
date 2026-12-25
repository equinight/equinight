# Security

Equinight runs on a testnet with tokens that have no value. The contracts have not been audited by a third party, so nobody should put real money in them. Anywhere except the testnet and a local chain, the pool only deploys with a fixed list of at most five wallets, hard caps of 20 stock tokens and 2,000 dollars, and a second price source as a guard.

**Found something?** Use "Report a vulnerability" under this repository's Security tab, so it stays private until it is fixed. Please include the steps or a failing test. There is no paid bounty.

Most useful: ways to take tokens from the pool or another trader, to fill an order past its limit, to lock funds, to stop a round from settling, or to read a sealed order before it is opened.

Already known, so no need to report: everything under "Known risks" in [docs/security-review.md](docs/security-review.md).
