// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";

interface IRealStock is IERC20, IStockToken {
    function uiMultiplier() external view returns (uint256);
    function paused() external view returns (bool);
}

/// The pilot with the real NVIDIA token, the real USDG and the real Chainlink feed, on a private copy of mainnet.
/// Runs only when FORK_RPC is set: FORK_RPC=https://rpc.mainnet.chain.robinhood.com forge test --mc MainnetForkTest -vv
contract MainnetForkTest is Test {
    IRealStock constant STOCK = IRealStock(0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC);
    IERC20 constant USD = IERC20(0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168);
    IPriceFeed constant FEED = IPriceFeed(0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15);
    address me = makeAddr("pilot wallet");

    function test_WholePilotWithRealTokens() public {
        string memory rpc = vm.envOr("FORK_RPC", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);
        assertEq(block.chainid, 4663);
        (, int256 answer,, uint256 at,) = FEED.latestRoundData();
        uint256 px = uint256(answer) * 1e10;
        console2.log("chainlink cents", px / 1e16, "hours old", (block.timestamp - at) / 3600);
        console2.log("multiplier", STOCK.uiMultiplier());

        SessionClock clock = new SessionClock(address(this));
        OracleAdapter oracle = new OracleAdapter(address(this), address(this), FEED, STOCK);
        address[] memory m = new address[](1);
        m[0] = me;
        uint256 g = gasleft();
        BatchPool pool = new BatchPool(STOCK, USD, clock, oracle, BatchPool.Config(180, 120, 600, 27, 30, 500, 100, 1e6, 3e18, 400e6), address(this), m);
        console2.log("pool deploy gas", g - gasleft());

        deal(address(STOCK), me, 3e18);
        deal(address(USD), me, 400e6);
        vm.startPrank(me);
        STOCK.approve(address(pool), 3e18);
        USD.approve(address(pool), 400e6);
        pool.deposit(3e18, 400e6);
        uint256 dx = 200e6 * 1e30 / px;
        pool.addLiquidity(dx, 200e6, 0);

        uint256 id = block.timestamp / 180 + 1;
        while (clock.overlaps(id * 180, id * 180 + 180)) ++id;
        vm.warp(id * 180);
        uint256 limit = px * 102 / 100;
        pool.commit(id, pool.sealOf(id, me, true, 0.01e18, limit, 0), 1e6, type(uint256).max);
        vm.warp(id * 180 + 120);
        pool.reveal(true, 0.01e18, limit, 0);
        vm.stopPrank();
        vm.warp(id * 180 + 180);
        vm.expectRevert(OracleAdapter.FarFromGuard.selector);
        oracle.push(px * 112 / 100, block.timestamp);
        oracle.push(px, block.timestamp);
        pool.settle();
        BatchPool.Order[] memory o = pool.ordersOf(id);
        assertApproxEqAbs(o[0].filled, 0.01e18, 1); // whole-wei rounding favours the pool

        uint256 mine = pool.shares(me);
        vm.startPrank(me);
        pool.removeLiquidity(mine, 0, 0);
        (uint128 s, uint128 q) = pool.accounts(me);
        pool.withdraw(s, q);
        vm.stopPrank();
        assertEq(STOCK.balanceOf(address(pool)), pool.reserveStock());
        assertEq(USD.balanceOf(address(pool)), pool.reserveQuote());
        console2.log("left behind for good, stock 1e-6 and usd 1e-6:", pool.reserveStock() / 1e12, pool.reserveQuote());
        console2.log("back in wallet, usd 1e-6", USD.balanceOf(me));
    }
}
