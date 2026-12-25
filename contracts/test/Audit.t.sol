// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Base} from "./Base.t.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";

/// One test per problem found in the stage 6 audit. Each of these failed, or cost an honest trader money, before the fix.
contract AuditTest is Base {
    uint256 constant ANY = type(uint256).max;
    address eve = makeAddr("eve");

    /// Signed in one round, mined in the next: refused, nothing lost.
    function test_LateCommitIsRefused() public {
        uint256 id = pool.currentEpoch();
        bytes32 seal = pool.sealOf(id, ann, true, 5e18, 220e18, SALT);
        _toEnd();
        vm.prank(ann);
        vm.expectRevert(BatchPool.WrongPhase.selector);
        pool.commit(id, seal, 100e6, ANY);
        vm.prank(ann);
        vm.expectRevert(BatchPool.WrongPhase.selector);
        pool.commit(id + 2, seal, 100e6, ANY); // too early is refused as well
        (, uint256 q) = _free(ann);
        assertEq(q, 100_000e6);
    }

    /// An older batch settles far higher after the seal: the order still opens with the bond it was sealed with.
    function test_PriceMoveDoesNotBlockTheReveal() public {
        _pendingBigBuy();
        _commit(bob, false, 50e18, 190e18, 102e6);
        oracle.push(240e18, block.timestamp);
        pool.settle();
        assertGt(pool.spot(), 240e18);
        _toReveal();
        _reveal(bob, false, 50e18, 190e18);
    }

    /// If the price moves before the seal lands, the trader's own ceiling refuses it.
    function test_PriceMoveBeforeTheSealIsRefused() public {
        _pendingBigBuy();
        uint256 id = pool.currentEpoch();
        bytes32 seal = pool.sealOf(id, bob, false, 50e18, 190e18, SALT);
        oracle.push(240e18, block.timestamp);
        pool.settle();
        vm.prank(bob);
        vm.expectRevert(BatchPool.PriceMoved.selector);
        pool.commit(id, seal, 102e6, 204e18);
    }

    function _pendingBigBuy() internal {
        _fund(ann, 0, 900_000e6);
        _commit(ann, true, 2_000e18, 400e18, 10_000e6);
        _toReveal();
        _reveal(ann, true, 2_000e18, 400e18);
        _toEnd();
    }

    /// Fifty tiny seals no longer shut anyone out, and whoever loses a place is paid back in full.
    function test_TinyBondsCannotBlockARound() public {
        _spam(0.2e6);
        uint256 id = pool.currentEpoch();
        _commitFails(BatchPool.EpochFull.selector, bob, true, 5e18, 220e18, 0.21e6); // must be a tenth bigger
        _commit(ann, true, 5e18, 220e18, 100e6);
        (, uint16 commits, uint128 bonds,,,) = pool.epochs(id);
        assertEq(commits, 50);
        assertEq(bonds, 49 * 0.2e6 + 100e6);
        (, uint256 q) = _free(eve);
        assertEq(q, 2_000e6 - 49 * 0.2e6);
        _toReveal();
        _reveal(ann, true, 5e18, 220e18);
        vm.startPrank(eve);
        vm.expectRevert(BatchPool.NoCommit.selector);
        pool.reveal(true, 1e17, 100e18, bytes32(uint256(0)));
        for (uint256 i = 1; i < 50; ++i) pool.reveal(true, 1e17, 100e18, bytes32(i));
        vm.stopPrank();
        _toEnd();
        oracle.push(200e18, block.timestamp);
        pool.settle();
        assertGt(pool.ordersOf(id)[0].filled, 0);
        _books();
    }

    /// Any run of extra bonds: the books stay exact and exactly fifty orders remain.
    function testFuzz_OutbiddingKeepsTheBooks(uint256 seed) public {
        _spam(1e6);
        for (uint256 i; i < 30; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            address who = h % 2 == 0 ? ann : bob;
            uint256 id = pool.currentEpoch();
            bytes32 seal = pool.sealOf(id, who, true, 1e17, 100e18, bytes32(i));
            vm.prank(who);
            try pool.commit(id, seal, 0.5e6 + (h >> 8) % 5e6, ANY) {} catch (bytes memory e) {
                assertEq(bytes4(e), BatchPool.EpochFull.selector);
            }
            (, uint16 commits,,,,) = pool.epochs(id);
            assertEq(commits, 50);
            _books();
        }
        _toEnd();
        pool.settle(); // nobody opened: every remaining bond goes to the pool, no more and no less
        _books();
    }

    function _spam(uint256 bond) internal {
        _fund(eve, 1e18, 2_000e6);
        uint256 id = pool.currentEpoch();
        for (uint256 i; i < 50; ++i) {
            bytes32 seal = pool.sealOf(id, eve, true, 1e17, 100e18, bytes32(i));
            vm.prank(eve);
            pool.commit(id, seal, bond, ANY);
        }
    }

    function _books() internal view {
        uint256 q = pool.reserveQuote();
        uint256 s = pool.reserveStock();
        address[4] memory all = [lp, ann, bob, eve];
        for (uint256 i; i < 4; ++i) {
            (uint256 a, uint256 b) = _free(all[i]);
            (s, q) = (s + a, q + b);
        }
        if (pool.settled() < pool.queueLength()) {
            (,, uint128 bonds,,,) = pool.epochs(pool.queue(pool.settled()));
            q += bonds;
        }
        assertEq(usd.balanceOf(address(pool)), q);
        assertEq(stock.balanceOf(address(pool)), s);
    }

    /// Small steps can't add up past the cap within the hour; the owner can still confirm a real jump.
    function test_ReporterCannotWalkPastTheCap() public {
        oracle.push(200e18, block.timestamp - 30);
        oracle.setReporter(bob);
        vm.startPrank(bob);
        oracle.push(240e18, block.timestamp - 20);
        vm.expectRevert(OracleAdapter.MoveTooBig.selector);
        oracle.push(241e18, block.timestamp - 10);
        vm.warp(block.timestamp + 1 hours);
        oracle.push(280e18, block.timestamp - 1);
        vm.expectRevert(OracleAdapter.MoveTooBig.selector);
        oracle.push(330e18, block.timestamp);
        vm.stopPrank();
        oracle.push(330e18, block.timestamp);
        vm.warp(block.timestamp + 5);
        vm.prank(bob);
        oracle.push(390e18, block.timestamp);
    }

    /// A lying price source can stop trades but can't take money out of the pool: x*y never falls and limits hold.
    function testFuzz_BadOutsidePriceNeverCostsThePool(uint256 px, uint256 q, bool buy) public {
        px = bound(px, 1e15, 1e24);
        q = bound(q, 1e18, 90e18);
        uint256 limit = buy ? 900e18 : 1e15;
        _commit(ann, buy, q, limit, 2_000e6);
        _toReveal();
        _reveal(ann, buy, q, limit);
        uint256 k = _k();
        _toEnd();
        oracle.push(px, block.timestamp);
        pool.settle();
        assertGe(_k(), k);
    }

    /// Selling into a batch, then taking everything out to the wallet.
    function test_SellThenWithdraw() public {
        _commit(bob, false, 10e18, 190e18, 25e6);
        _toReveal();
        _reveal(bob, false, 10e18, 190e18);
        _toEnd();
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (uint256 s, uint256 q) = _free(bob);
        assertApproxEqAbs(s, 90e18, 50);
        assertGe(q, 100_000e6 + 10 * 190e6 - 1);
        vm.prank(bob);
        pool.withdraw(s, q);
        assertEq(stock.balanceOf(bob), s);
        assertEq(usd.balanceOf(bob), q);
        _books();
    }

    /// Holding a whole round costs a tenth of every bond, and the pool gets it. A round with room costs nothing extra.
    function test_FullRoundIsNotFree() public {
        _spam(100e6 / 4);
        uint256 id = pool.currentEpoch();
        assertEq(pool.placePrice(id), 27.5e6);
        assertEq(pool.placePrice(id + 1), 0);
        uint256 y = pool.reserveQuote();
        _toReveal();
        vm.startPrank(eve);
        for (uint256 i; i < 50; ++i) pool.reveal(true, 1e17, 100e18, bytes32(i));
        vm.stopPrank();
        _toEnd();
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (, uint256 q) = _free(eve);
        assertEq(q, 2_000e6 - 50 * 2.5e6);
        assertEq(pool.reserveQuote(), y + 50 * 2.5e6);
        _books();
    }

    /// No prices while orders keep coming: new rounds pause, the old ones cancel, and providers get out.
    function test_LiquidityReopensWithoutPrices() public {
        uint256 opened;
        uint256 refused;
        for (uint256 i; i < 40; ++i) {
            uint256 id = pool.currentEpoch();
            bytes32 seal = pool.sealOf(id, ann, true, 1e18, 220e18, SALT);
            vm.prank(ann);
            try pool.commit(id, seal, 100e6, ANY) {
                _toReveal();
                _reveal(ann, true, 1e18, 220e18);
            } catch {
                ++refused;
            }
            _toEnd();
            for (uint256 j; j < 3; ++j) {
                try pool.settle() {} catch { break; }
            }
            if (pool.liquidityOpen()) ++opened;
        }
        assertGt(refused, 0);
        assertGt(opened, 3);
        (, uint256 q) = _free(ann);
        assertLe(100_000e6 - q, 3 * 220e6); // nothing lost, only the last rounds still open
    }

    /// Everyone leaves, someone returns: the price is still sane and the newcomer keeps the deposit.
    function test_EmptiedPoolKeepsItsPrice() public {
        uint256 all = pool.shares(lp);
        vm.prank(lp);
        pool.removeLiquidity(all, 0, 0);
        assertApproxEqRel(pool.spot(), 200e18, 1e12);
        vm.prank(bob);
        pool.addLiquidity(25e18, 5_000e6, 0);
        (uint256 s, uint256 q) = _free(bob);
        assertApproxEqRel(100_000e6 - q, 5_000e6, 1e12);
        assertApproxEqRel(100e18 - s, 25e18, 1e12);
        _books();
    }

    function test_FirstDepositHasAFloor() public {
        _deploy(180, 120);
        _fund(ann, 100e18, 100_000e6);
        vm.prank(ann);
        vm.expectRevert(BatchPool.BadAmount.selector);
        pool.addLiquidity(4e18, 999e6, 0);
        vm.prank(ann);
        pool.addLiquidity(5e18, 1_000e6, 0);
    }
}
