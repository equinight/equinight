// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";

/// Behaves like the real stock token where it matters: pause, block, burn from anyone, oracle pause.
contract IssuedToken is ERC20 {
    uint8 immutable _dec;
    bool public paused;
    bool public oraclePaused;
    mapping(address => bool) public blocked;

    constructor(uint8 d) ERC20("t", "t") { _dec = d; }
    function decimals() public view override returns (uint8) { return _dec; }
    function mint(address to, uint256 n) external { _mint(to, n); }
    function adminBurn(address from, uint256 n) external { _burn(from, n); }
    function setPaused(bool v) external { paused = v; }
    function setOraclePaused(bool v) external { oraclePaused = v; }
    function setBlocked(address a, bool v) external { blocked[a] = v; }
    function _update(address a, address b, uint256 n) internal override {
        if (a != address(0) && b != address(0)) require(!paused && !blocked[a] && !blocked[b], "no transfer");
        super._update(a, b, n);
    }
}

contract Feed is IPriceFeed {
    int256 public answer;
    uint256 public at;
    function set(int256 a, uint256 t) external { (answer, at) = (a, t); }
    function decimals() external pure returns (uint8) { return 8; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) { return (1, answer, at, at, 1); }
}

contract PilotTest is Test {
    uint256 constant SAT = 1797076800; // Sat 12 Dec 2026 12:00 UTC
    address me = makeAddr("me");
    address other = makeAddr("other");
    IssuedToken stock;
    IssuedToken usd;
    Feed feed;
    SessionClock clock;
    OracleAdapter oracle;
    BatchPool pool;

    function _config() internal pure returns (BatchPool.Config memory) {
        return BatchPool.Config(180, 120, 600, 27, 30, 500, 100, 1e6, 10e18, 1_000e6);
    }

    function _me() internal view returns (address[] memory m) {
        m = new address[](1);
        m[0] = me;
    }

    function setUp() public {
        vm.chainId(4663);
        vm.warp(SAT);
        stock = new IssuedToken(18);
        usd = new IssuedToken(6);
        feed = new Feed();
        feed.set(200e8, SAT - 1 days);
        clock = new SessionClock(address(this));
        oracle = new OracleAdapter(address(this), address(this), feed, IStockToken(address(stock)));
        pool = new BatchPool(stock, usd, clock, oracle, _config(), address(this), _me());
        address[2] memory who = [me, other];
        for (uint256 i; i < 2; ++i) {
            stock.mint(who[i], 100e18);
            usd.mint(who[i], 100_000e6);
            vm.startPrank(who[i]);
            stock.approve(address(pool), type(uint256).max);
            usd.approve(address(pool), type(uint256).max);
            vm.stopPrank();
        }
        vm.startPrank(me);
        pool.deposit(4e18, 800e6);
        pool.addLiquidity(2e18, 400e6, 0);
        vm.stopPrank();
    }

    function _held() internal view {
        (uint128 s, uint128 q) = pool.accounts(me);
        assertEq(pool.heldStock(), stock.balanceOf(address(pool)));
        assertEq(pool.heldQuote(), usd.balanceOf(address(pool)));
        assertGe(pool.heldStock(), pool.reserveStock() + s);
        assertGe(pool.heldQuote(), pool.reserveQuote() + q);
    }

    function _round(uint256 limit) internal returns (uint256 id) {
        vm.warp((block.timestamp / 180 + 1) * 180);
        id = pool.currentEpoch();
        vm.startPrank(me);
        pool.commit(id, pool.sealOf(id, me, true, 0.1e18, limit, 0), 1e6, type(uint256).max);
        vm.warp(id * 180 + 120);
        pool.reveal(true, 0.1e18, limit, 0);
        vm.stopPrank();
        vm.warp((id + 1) * 180);
    }

    function test_MainnetOnlyAsPilot() public {
        BatchPool.Config memory c = _config();
        address[] memory none = new address[](0);
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), none);
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), new address[](6));
        c.capQuote = 2_000e6 + 1;
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), _me());
        c = _config();
        c.capStock = 0;
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), _me());
        OracleAdapter bare = new OracleAdapter(address(this), address(this), IPriceFeed(address(0)), IStockToken(address(0)));
        vm.expectRevert(BatchPool.PilotOnly.selector);
        new BatchPool(stock, usd, clock, bare, _config(), address(this), _me());
    }

    function test_OnlyMembersAndOnlyToTheCap() public {
        vm.prank(other);
        vm.expectRevert(BatchPool.NotMember.selector);
        pool.deposit(1e18, 0);
        vm.startPrank(me);
        vm.expectRevert(BatchPool.OverCap.selector);
        pool.deposit(0, 200e6 + 1);
        vm.expectRevert(BatchPool.OverCap.selector);
        pool.deposit(6e18 + 1, 0);
        pool.deposit(6e18, 200e6);
        pool.withdraw(1e18, 0);
        pool.deposit(1e18, 0);
        vm.stopPrank();
        _held();
    }

    function test_GiftsDontFillTheCap() public {
        vm.prank(other);
        usd.transfer(address(pool), 50_000e6);
        vm.prank(me);
        pool.deposit(0, 200e6);
    }

    function test_RoundSettles() public {
        uint256 id = _round(210e18);
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (BatchPool.Status s,,,,,) = pool.epochs(id);
        assertEq(uint8(s), uint8(BatchPool.Status.Settled));
        _held();
    }

    function test_GuardAppliesToEveryoneAndBadPricesCancel() public {
        uint256 id = _round(210e18);
        vm.expectRevert(OracleAdapter.FarFromGuard.selector);
        oracle.push(220e18 + 1, block.timestamp);
        vm.expectRevert(OracleAdapter.FarFromGuard.selector);
        oracle.push(180e18 - 1, block.timestamp);
        stock.setOraclePaused(true);
        vm.expectRevert(OracleAdapter.GuardSilent.selector);
        oracle.push(200e18, block.timestamp);
        stock.setOraclePaused(false);
        feed.set(200e8, block.timestamp - 5 days - 1);
        vm.expectRevert(OracleAdapter.GuardSilent.selector);
        oracle.push(200e18, block.timestamp);
        feed.set(0, block.timestamp);
        vm.expectRevert(OracleAdapter.GuardSilent.selector);
        oracle.push(200e18, block.timestamp);
        vm.warp(block.timestamp + 661);
        pool.settle();
        (BatchPool.Status s,,,,,) = pool.epochs(id);
        assertEq(uint8(s), uint8(BatchPool.Status.Cancelled));
        (, uint128 q) = pool.accounts(me);
        assertEq(q, 400e6);
    }

    function test_PausedStockStillLetsDollarsOut() public {
        uint256 id = _round(210e18);
        stock.setPaused(true);
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (BatchPool.Status s,,,,,) = pool.epochs(id);
        assertEq(uint8(s), uint8(BatchPool.Status.Settled));
        uint256 mine = pool.shares(me);
        vm.startPrank(me);
        pool.removeLiquidity(mine, 0, 0);
        (uint128 st, uint128 q) = pool.accounts(me);
        vm.expectRevert("no transfer");
        pool.withdraw(st, q);
        pool.withdraw(0, q);
        stock.setPaused(false);
        pool.withdraw(st, 0);
        vm.stopPrank();
        _held();
    }

    function test_BurnDuringARoundCancelsIt() public {
        uint256 id = _round(210e18);
        stock.adminBurn(address(pool), 4e18);
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (BatchPool.Status s,,,,,) = pool.epochs(id);
        assertEq(uint8(s), uint8(BatchPool.Status.Cancelled));
        vm.prank(me);
        pool.withdraw(0, 400e6);
        assertEq(usd.balanceOf(me), 100_000e6 - 400e6);
    }

    function test_SilentTokenCannotBlockSettling() public {
        uint256 id = _round(210e18);
        vm.mockCallRevert(address(stock), abi.encodeWithSignature("balanceOf(address)", address(pool)), "");
        oracle.push(200e18, block.timestamp);
        pool.settle();
        (BatchPool.Status s,,,,,) = pool.epochs(id);
        assertEq(uint8(s), uint8(BatchPool.Status.Cancelled));
    }

    function test_NoSwapsWhileASplitIsApplied() public {
        vm.warp(1797258600 + 1 hours); // Mon 14 Dec 2026, main session
        vm.startPrank(me);
        pool.swap(true, 1e6, 0, block.timestamp);
        stock.setOraclePaused(true);
        vm.expectRevert(BatchPool.IsPaused.selector);
        pool.swap(true, 1e6, 0, block.timestamp);
    }

    function test_PriceWaitMustBeSane() public {
        BatchPool.Config memory c = _config();
        c.priceWait = 419;
        vm.expectRevert(BatchPool.BadConfig.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), _me());
        c.priceWait = 1 days + 1;
        vm.expectRevert(BatchPool.BadConfig.selector);
        new BatchPool(stock, usd, clock, oracle, c, address(this), _me());
        c.priceWait = 420;
        new BatchPool(stock, usd, clock, oracle, c, address(this), _me());
    }

    function test_BurnedTokensStopNewMoneyNotLeaving() public {
        stock.adminBurn(address(pool), 1e18);
        assertFalse(pool.whole());
        uint256 id = pool.currentEpoch();
        uint256 mine = pool.shares(me);
        vm.startPrank(me);
        vm.expectRevert(BatchPool.TokensMissing.selector);
        pool.deposit(1e18, 0);
        vm.expectRevert(BatchPool.TokensMissing.selector);
        pool.addLiquidity(1e18, 200e6, 0);
        vm.expectRevert(BatchPool.TokensMissing.selector);
        pool.swap(true, 1e6, 0, block.timestamp);
        vm.expectRevert(BatchPool.TokensMissing.selector);
        pool.commit(id, bytes32(uint256(1)), 1e6, type(uint256).max);
        pool.removeLiquidity(mine, 0, 0);
        (, uint128 q) = pool.accounts(me);
        pool.withdraw(2e18, q);
        vm.stopPrank();
        stock.mint(address(pool), 1e18);
        assertTrue(pool.whole());
    }
}
