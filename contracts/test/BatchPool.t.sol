// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Base} from "./Base.t.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";
import {ClearingMath} from "../src/ClearingMath.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract BatchPoolTest is Base {
    uint256 constant MON_OPEN = 1797258600; // Mon 14 Dec 2026 14:30 UTC, 09:30 New York

    function _settleAt(uint256 price) internal {
        _toEnd();
        oracle.push(price, block.timestamp);
        pool.settle();
    }

    function test_EveryoneGetsOnePrice() public {
        _commit(ann, true, 5e18, 220e18, 100e6);
        _commit(bob, false, 2e18, 180e18, 100e6);
        _toReveal();
        _reveal(ann, true, 5e18, 220e18);
        _reveal(bob, false, 2e18, 180e18);
        uint256 id = pool.currentEpoch();
        uint256 k = _k();
        _settleAt(200e18);
        (, , , uint128 p,,) = pool.epochs(id);
        (uint256 as_, uint256 aq) = _free(ann);
        (uint256 bs, uint256 bq) = _free(bob);
        assertApproxEqAbs(as_, 105e18, 50); // whole-wei rounding favours the pool
        assertEq(bs, 98e18);
        assertEq(aq, 100_000e6 - Math.mulDiv((as_ - 100e18) * 10_027, p, 1e34, Math.Rounding.Ceil));
        assertEq(bq, 100_000e6 + Math.mulDiv(2e18 * 9_973, p, 1e34));
        assertGt(_k(), k);
        assertApproxEqRel(p, 200e18, 0.002e18);
    }

    function test_SealShowsOnlyABond() public {
        _commit(ann, true, 5e18, 220e18, 500e6);
        assertEq(pool.ordersOf(pool.currentEpoch()).length, 0);
        (, uint256 q) = _free(ann);
        assertEq(q, 100_000e6 - 500e6);
        _toReveal();
        _reveal(ann, true, 5e18, 220e18);
        (, q) = _free(ann);
        assertEq(q, 100_000e6 - 1_100e6); // bond back, only the order is locked
    }

    function test_UnrevealedBondGoesToThePool() public {
        _commit(ann, true, 5e18, 220e18, 100e6);
        uint256 y = pool.reserveQuote();
        _toEnd();
        pool.settle(); // nobody revealed, so no price is needed
        assertEq(pool.reserveQuote(), y + 100e6);
        vm.warp(block.timestamp + 120);
        vm.expectRevert(BatchPool.NoCommit.selector);
        _reveal(ann, true, 5e18, 220e18);
    }

    function test_RevealRules() public {
        vm.expectRevert(BatchPool.WrongPhase.selector);
        _reveal(ann, true, 1e18, 200e18);
        _commit(ann, true, 60e18, 200e18, 100e6); // $12,000 needs a $120 bond
        _commit(ann, false, 60e18, 1, 100e6); // a tiny sell limit doesn't hide the size
        _commit(ann, true, 1e15, 200e18, 100e6); // $0.20
        _commit(ann, false, 1_000e18, 1e18, 5_000e6); // more stock than Ann has
        _toReveal();
        vm.expectRevert(BatchPool.BondTooSmall.selector);
        _reveal(ann, true, 60e18, 200e18);
        vm.expectRevert(BatchPool.BondTooSmall.selector);
        _reveal(ann, false, 60e18, 1);
        vm.expectRevert(BatchPool.OrderTooSmall.selector);
        _reveal(ann, true, 1e15, 200e18);
        vm.expectRevert(BatchPool.NotEnough.selector);
        _reveal(ann, false, 1_000e18, 1e18);
        vm.expectRevert(BatchPool.NoCommit.selector);
        _reveal(bob, true, 60e18, 200e18); // someone else's order
        _commitFails(BatchPool.WrongPhase.selector, ann, true, 1e18, 200e18, 100e6);
    }

    function test_CopyingASealDoesNotBlockOrHelp() public {
        uint256 id = pool.currentEpoch();
        bytes32 seal = pool.sealOf(id, ann, true, 1e18, 210e18, SALT);
        vm.prank(bob);
        pool.commit(id, seal, 100e6, type(uint256).max);
        vm.prank(ann);
        pool.commit(id, seal, 100e6, type(uint256).max);
        vm.prank(ann);
        vm.expectRevert(BatchPool.AlreadyCommitted.selector);
        pool.commit(id, seal, 100e6, type(uint256).max);
        _toReveal();
        _reveal(ann, true, 1e18, 210e18);
        vm.expectRevert(BatchPool.NoCommit.selector);
        _reveal(bob, true, 1e18, 210e18);
        vm.expectRevert(BatchPool.NoCommit.selector);
        _reveal(ann, true, 1e18, 210e18); // twice
    }

    function test_FirstPriceAfterTheRevealCounts() public {
        oracle.push(150e18, block.timestamp);
        _commit(ann, true, 1e18, 260e18, 100e6);
        _toReveal();
        _reveal(ann, true, 1e18, 260e18);
        vm.expectRevert(BatchPool.WrongPhase.selector);
        pool.settle();
        uint256 id = pool.currentEpoch();
        _toEnd();
        vm.expectRevert(BatchPool.WaitingForPrice.selector);
        pool.settle();
        vm.warp(block.timestamp + 5);
        oracle.push(201e18, block.timestamp);
        vm.warp(block.timestamp + 60);
        oracle.push(240e18, block.timestamp);
        pool.settle();
        (,,,, uint128 outside,) = pool.epochs(id);
        assertEq(outside, 201e18);
    }

    function test_NoPriceMeansEveryoneIsPaidBack() public {
        _commit(ann, true, 5e18, 220e18, 100e6);
        _commit(bob, false, 5e18, 180e18, 100e6);
        _toReveal();
        _reveal(ann, true, 5e18, 220e18);
        _reveal(bob, false, 5e18, 180e18);
        uint256 k = _k();
        _toEnd();
        uint256 end = block.timestamp;
        vm.warp(end + 660);
        vm.expectRevert(BatchPool.WaitingForPrice.selector);
        pool.settle();
        vm.warp(end + 661);
        oracle.push(200e18, block.timestamp - 60); // observed one second too late
        pool.settle();
        (uint256 s, uint256 q) = _free(ann);
        assertEq(s, 100e18);
        assertEq(q, 100_000e6);
        (s, q) = _free(bob);
        assertEq(s, 100e18);
        assertEq(q, 100_000e6);
        assertEq(_k(), k);
    }

    function test_BandCapsTheDamageOfOneBigOrder() public {
        _fund(ann, 0, 900_000e6);
        _commit(ann, true, 2_000e18, 400e18, 10_000e6);
        _toReveal();
        _reveal(ann, true, 2_000e18, 400e18);
        uint256 id = pool.currentEpoch();
        _settleAt(200e18);
        (,,, uint128 p,,) = pool.epochs(id);
        assertEq(p, 210e18); // the band's edge
        assertLt(pool.ordersOf(id)[0].filled, 2_000e18);
        (uint256 s, uint256 q) = _free(ann);
        assertEq(s, 100e18 + pool.ordersOf(id)[0].filled);
        assertGt(q, 900_000e6); // the unfilled part came back
    }

    function test_LiquidityWaitsForTheBatch() public {
        assertTrue(pool.liquidityOpen());
        _commit(ann, true, 1e18, 220e18, 100e6);
        assertTrue(pool.liquidityOpen()); // sealed orders tell a provider nothing
        _toReveal();
        vm.startPrank(lp);
        vm.expectRevert(BatchPool.BatchPending.selector);
        pool.removeLiquidity(1e9, 0, 0);
        vm.expectRevert(BatchPool.BatchPending.selector);
        pool.addLiquidity(1e18, 200e6, 0);
        vm.stopPrank();
        _toEnd();
        _commit(bob, true, 1e18, 220e18, 100e6); // the next epoch is already filling
        assertFalse(pool.liquidityOpen());
        pool.settle();
        assertTrue(pool.liquidityOpen());
        uint256 all = pool.shares(lp);
        vm.prank(lp);
        pool.removeLiquidity(all, 0, 0);
        assertEq(pool.shares(lp), 0);
        assertEq(pool.totalShares(), pool.shares(address(0)));
        assertApproxEqAbs(pool.reserveQuote(), 100e6, 1e6); // what the first deposit left behind, plus its part of the fees
        assertApproxEqRel(pool.spot(), 200e18, 0.02e18);
    }

    function test_PauseNeverTrapsMoney() public {
        _commit(ann, true, 1e18, 220e18, 100e6);
        pool.setPaused(true);
        _commitFails(BatchPool.IsPaused.selector, bob, true, 1e18, 220e18, 100e6);
        _toReveal();
        _reveal(ann, true, 1e18, 220e18);
        _settleAt(200e18);
        (uint256 s, uint256 q) = _free(ann);
        vm.prank(ann);
        pool.withdraw(s, q);
        assertEq(stock.balanceOf(ann), s);
        uint256 all = pool.shares(lp);
        vm.prank(lp);
        pool.removeLiquidity(all, 0, 0);
        vm.prank(ann);
        vm.expectRevert(BatchPool.NotEnough.selector);
        pool.withdraw(1, 0);
    }

    function test_MainSessionSwapsAndClosesBatches() public {
        vm.expectRevert(BatchPool.MainSessionClosed.selector);
        vm.prank(ann);
        pool.swap(true, 100e6, 0, block.timestamp);
        vm.warp(MON_OPEN - 180);
        _commit(ann, true, 1e18, 220e18, 100e6); // the last epoch before the open is fine
        vm.warp(MON_OPEN);
        _commitFails(BatchPool.MainSessionOpen.selector, bob, true, 1e18, 220e18, 100e6);
        vm.prank(ann);
        vm.expectRevert(BatchPool.BatchPending.selector);
        pool.swap(true, 100e6, 0, block.timestamp);
        pool.settle();
        uint256 k = _k();
        vm.startPrank(ann);
        uint256 out = pool.swap(true, 1_000e6, 0, block.timestamp);
        assertApproxEqRel(out, 4.98e18, 0.003e18);
        vm.expectRevert(BatchPool.Slippage.selector);
        pool.swap(false, out, 1_000e6, block.timestamp);
        vm.expectRevert(BatchPool.Expired.selector);
        pool.swap(false, out, 0, block.timestamp - 1);
        pool.swap(false, out, 0, block.timestamp);
        vm.stopPrank();
        assertGt(_k(), k);
    }

    function test_FiftyOrdersFitAndTheNextIsRefused() public {
        for (uint256 i; i < 50; ++i) {
            address t = vm.addr(i + 1);
            _fund(t, 10e18, 10_000e6);
            _commit(t, i % 2 == 0, (i + 1) * 1e17, (180 + i % 40) * 1e18, 100e6);
        }
        _commitFails(BatchPool.EpochFull.selector, ann, true, 1e18, 200e18, 100e6);
        _toReveal();
        for (uint256 i; i < 50; ++i) _reveal(vm.addr(i + 1), i % 2 == 0, (i + 1) * 1e17, (180 + i % 40) * 1e18);
        _toEnd();
        oracle.push(200e18, block.timestamp);
        uint256 g = gasleft();
        pool.settle();
        g -= gasleft();
        emit log_named_uint("gas to settle 50 orders", g);
        assertLt(g, 5_000_000);
    }

    function test_OracleRules() public {
        oracle.push(100e18, block.timestamp);
        vm.expectRevert(OracleAdapter.BadTime.selector);
        oracle.push(100e18, block.timestamp);
        vm.warp(block.timestamp + 100);
        vm.expectRevert(OracleAdapter.BadTime.selector);
        oracle.push(100e18, block.timestamp - 61);
        vm.expectRevert(OracleAdapter.BadTime.selector);
        oracle.push(100e18, block.timestamp + 1);
        vm.expectRevert(OracleAdapter.BadPrice.selector);
        oracle.push(0, block.timestamp);
        vm.prank(ann);
        vm.expectRevert(OracleAdapter.NotReporter.selector);
        oracle.push(100e18, block.timestamp);
        oracle.setReporter(bob);
        vm.prank(bob);
        vm.expectRevert(OracleAdapter.MoveTooBig.selector);
        oracle.push(121e18, block.timestamp);
        oracle.push(133e18, block.timestamp); // the owner can confirm a real jump
    }

    function test_OnlyOwner() public {
        vm.startPrank(ann);
        vm.expectRevert();
        pool.setPaused(true);
        vm.expectRevert();
        oracle.setReporter(ann);
        vm.expectRevert();
        clock.setDays(new uint256[](1), SessionClock.Day.Holiday);
    }

    function test_RefusesMainnet() public {
        vm.chainId(4663);
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, oracle, BatchPool.Config(180, 120, 600, 27, 30, 500, 100, 10e6, 0, 0), address(this), new address[](0));
    }

    function test_RefusesTokensThatTakeACut() public {
        Taxed t = new Taxed();
        BatchPool p = new BatchPool(IERC20(address(t)), usd, clock, oracle, BatchPool.Config(180, 120, 600, 27, 30, 500, 100, 10e6, 0, 0), address(this), new address[](0));
        t.approve(address(p), 1e18);
        vm.expectRevert(BatchPool.BadAmount.selector);
        p.deposit(1e18, 0);
    }

    /// Two traders, any sizes and limits, any outside price: never worse than the limit, never fails, pool never loses k.
    function testFuzz_NoFillWorseThanTheLimit(uint256 q1, uint256 l1, bool b1, uint256 q2, uint256 l2, bool b2, uint256 px) public {
        (q1, q2) = (bound(q1, 1e17, 90e18), bound(q2, 1e17, 90e18));
        (l1, l2) = (bound(l1, 100e18, 400e18), bound(l2, 100e18, 400e18));
        px = bound(px, 20e18, 2_000e18);
        _commit(ann, b1, q1, l1, 2_000e6);
        _commit(bob, b2, q2, l2, 2_000e6);
        _toReveal();
        _reveal(ann, b1, q1, l1);
        _reveal(bob, b2, q2, l2);
        uint256 k = _k();
        _settleAt(px);
        assertGe(_k(), k);
        _check(ann, b1, q1, l1);
        _check(bob, b2, q2, l2);
    }

    function _check(address who, bool buy, uint256 q, uint256 l) internal view {
        (uint256 s, uint256 u) = _free(who);
        if (buy) {
            uint256 got = s - 100e18;
            assertLe(got, q);
            assertLe(100_000e6 - u, Math.mulDiv(got, l, 1e30, Math.Rounding.Ceil));
        } else {
            uint256 sold = 100e18 - s;
            assertLe(sold, q);
            assertGe(u - 100_000e6 + 1, Math.mulDiv(sold, l, 1e30));
        }
    }

    /// At the chosen price no one who is fully in the money is left out while the pool would still trade.
    function testFuzz_ClearingBalances(uint256 seed, uint256 x, uint256 px) public pure {
        x = bound(x, 1e18, 1e26);
        px = bound(px, 1e18, 10_000e18);
        uint256 y = Math.mulDiv(x, px, 1e30);
        uint256 n = seed % 12;
        (uint256[] memory l, uint256[] memory q, bool[] memory b) = (new uint256[](n), new uint256[](n), new bool[](n));
        for (uint256 i; i < n; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            (l[i], q[i], b[i]) = (px * (8_000 + h % 4_000) / 10_000, 1 + (h >> 64) % (x / 20), (h >> 32) % 2 == 0);
        }
        ClearingMath.Result memory r = ClearingMath.clear(l, q, b, x, y, px / 100, px * 100);
        int256 s = ClearingMath.poolSells(x, y, r.price);
        int256 net = int256(r.bidFill) - int256(r.askFill);
        assertTrue(r.bidFill <= r.bidQty && r.askFill <= r.askQty);
        assertTrue(s >= 0 ? net >= 0 && net <= s : net <= 0 && net >= s);
        assertTrue(r.bidFill == r.bidQty || r.askFill == r.askQty); // one side is always done
    }
}

contract Taxed is ERC20("Taxed", "TAX") {
    constructor() {
        _mint(msg.sender, 1e24);
    }

    function _update(address a, address b, uint256 v) internal override {
        super._update(a, b, a == address(0) ? v : v * 99 / 100);
    }
}
