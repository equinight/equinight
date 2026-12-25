// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";
import {MockStock, MockUSDC} from "../src/mocks/MockToken.sol";

contract Base is Test {
    uint256 constant SAT = 1797075000; // Sat 12 Dec 2026 11:30 UTC, on a 900 s and 180 s boundary
    MockStock stock;
    MockUSDC usd;
    SessionClock clock;
    OracleAdapter oracle;
    BatchPool pool;
    address lp = makeAddr("lp");
    address ann = makeAddr("ann");
    address bob = makeAddr("bob");
    bytes32 constant SALT = keccak256("salt");

    function setUp() public virtual {
        vm.warp(SAT);
        _deploy(180, 120);
        _fund(lp, 10_000e18, 2_000_000e6);
        vm.prank(lp);
        pool.addLiquidity(5_000e18, 1_000_000e6, 0); // $200
        _fund(ann, 100e18, 100_000e6);
        _fund(bob, 100e18, 100_000e6);
    }

    function _deploy(uint32 epoch, uint32 window) internal {
        stock = new MockStock(address(this), 1e24);
        usd = new MockUSDC(address(this), 1e15);
        clock = new SessionClock(address(this));
        oracle = new OracleAdapter(address(this), address(this), IPriceFeed(address(0)), IStockToken(address(0)));
        pool = new BatchPool(stock, usd, clock, oracle, BatchPool.Config(epoch, window, epoch == 180 ? 600 : 2 * epoch + window, 27, 30, 500, 100, 10e6, 0, 0), address(this), new address[](0));
    }

    function _fund(address who, uint256 s, uint256 q) internal {
        stock.transfer(who, s);
        usd.transfer(who, q);
        vm.startPrank(who);
        stock.approve(address(pool), type(uint256).max);
        usd.approve(address(pool), type(uint256).max);
        pool.deposit(s, q);
        vm.stopPrank();
    }

    function _commit(address who, bool buy, uint256 qty, uint256 limit, uint256 bond) internal {
        uint256 id = pool.currentEpoch();
        bytes32 seal = pool.sealOf(id, who, buy, qty, limit, SALT);
        vm.prank(who);
        pool.commit(id, seal, bond, type(uint256).max);
    }

    function _commitFails(bytes4 why, address who, bool buy, uint256 qty, uint256 limit, uint256 bond) internal {
        uint256 id = pool.currentEpoch();
        bytes32 seal = pool.sealOf(id, who, buy, qty, limit, SALT);
        vm.prank(who);
        vm.expectRevert(why);
        pool.commit(id, seal, bond, type(uint256).max);
    }

    function _reveal(address who, bool buy, uint256 qty, uint256 limit) internal {
        vm.prank(who);
        pool.reveal(buy, qty, limit, SALT);
    }

    function _toReveal() internal {
        vm.warp(pool.currentEpoch() * pool.epochLength() + pool.commitWindow());
    }

    function _toEnd() internal {
        vm.warp((pool.currentEpoch() + 1) * pool.epochLength());
    }

    function _free(address who) internal view returns (uint256 s, uint256 q) {
        (s, q) = pool.accounts(who);
    }

    function _k() internal view returns (uint256) {
        return pool.reserveStock() * pool.reserveQuote();
    }
}
