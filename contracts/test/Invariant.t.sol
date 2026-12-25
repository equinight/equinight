// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Base} from "./Base.t.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";
import {MockStock, MockUSDC} from "../src/mocks/MockToken.sol";
import {Test} from "forge-std/Test.sol";

/// Random traders, providers, price gaps, missed reveals and missed prices over many epochs.
contract Actor is Test {
    struct Sealed { uint256 id; address who; bool buy; uint256 qty; uint256 limit; }

    BatchPool pool;
    OracleAdapter oracle;
    MockStock stock;
    MockUSDC usd;
    address[] public users;
    Sealed[] open;
    uint256 public price = 200e18;
    uint256 public settles;
    uint256 public fills;
    uint256 public cancels;
    uint256 public swaps;
    uint256 public badSettle;
    uint256 public worst; // value per share never falls: k / shares^2

    constructor(BatchPool p, OracleAdapter o, MockStock s, MockUSDC u, address[] memory who) {
        (pool, oracle, stock, usd, users) = (p, o, s, u, who);
    }

    function commit(uint256 u, bool buy, uint256 qty, uint256 off) external {
        address who = users[u % users.length];
        uint256 limit = price * bound(off, 9_000, 11_000) / 10_000;
        qty = bound(qty, 1e17, 40e18);
        uint256 id = pool.currentEpoch(); // read before the prank, which only covers the next call
        bytes32 s = pool.sealOf(id, who, buy, qty, limit, bytes32(open.length));
        vm.prank(who);
        try pool.commit(id, s, 200e6, type(uint256).max) { open.push(Sealed(id, who, buy, qty, limit)); } catch { open.push(); }
    }

    function reveal(uint256 skip) external {
        uint256 id = pool.currentEpoch();
        vm.warp(vm.getBlockTimestamp() < id * 180 + 120 ? id * 180 + 120 : vm.getBlockTimestamp());
        for (uint256 i = open.length > 12 ? open.length - 12 : 0; i < open.length; ++i) {
            Sealed memory o = open[i];
            if (o.id != id || uint256(keccak256(abi.encode(skip, i))) % 5 == 0) continue;
            vm.prank(o.who);
            try pool.reveal(o.buy, o.qty, o.limit, bytes32(i)) {} catch {}
        }
    }

    function finish(uint256 move, uint256 late) external {
        vm.warp((pool.currentEpoch() + 1) * 180);
        if (late % 8 == 0) vm.warp(vm.getBlockTimestamp() + 700);
        price = price * bound(move, 8_500, 11_700) / 10_000;
        if (price < 1e18) price = 1e18;
        if (price > 1e23) price = 1e23;
        oracle.push(price, vm.getBlockTimestamp());
        settle();
    }

    /// A whole epoch: several traders seal, most reveal, a price arrives or doesn't.
    function round(uint256 seed) external {
        if (vm.getBlockTimestamp() % 180 >= 120) vm.warp((pool.currentEpoch() + 1) * 180);
        for (uint256 i; i < 1 + seed % 9; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            this.commit(h, h & 256 == 0, h >> 16, h >> 96);
        }
        this.reveal(seed);
        this.finish(seed >> 32, seed >> 200);
    }

    function settle() public {
        while (pool.settled() < pool.queueLength()) {
            uint256 id = pool.queue(pool.settled());
            if (vm.getBlockTimestamp() < (id + 1) * 180) break;
            uint256 k = pool.reserveStock() * pool.reserveQuote();
            try pool.settle() {} catch (bytes memory e) {
                if (bytes4(e) != BatchPool.WaitingForPrice.selector) ++badSettle;
                break;
            }
            if (pool.reserveStock() * pool.reserveQuote() < k) ++badSettle;
            (BatchPool.Status st,,,,,) = pool.epochs(id);
            if (st == BatchPool.Status.Settled) ++settles;
            else ++cancels;
            BatchPool.Order[] memory o = pool.ordersOf(id);
            for (uint256 i; i < o.length; ++i) if (o[i].filled != 0) ++fills;
        }
    }

    function liquidity(uint256 u, bool add, uint256 amount) external {
        address who = users[u % users.length];
        uint256 before = _share();
        vm.startPrank(who);
        if (add) { try pool.addLiquidity(bound(amount, 1, 20e18), 10_000e6, 0) {} catch {} }
        else { try pool.removeLiquidity(bound(amount, 1, pool.shares(who) + 1), 0, 0) {} catch {} }
        vm.stopPrank();
        if (_share() < before) ++worst;
    }

    function cash(uint256 u, uint256 s, uint256 q, bool out) external {
        address who = users[u % users.length];
        vm.startPrank(who);
        if (out) { try pool.withdraw(bound(s, 0, 5e18), bound(q, 0, 1_000e6)) {} catch {} }
        else { try pool.deposit(bound(s, 0, 5e18), bound(q, 0, 1_000e6)) {} catch {} }
        vm.stopPrank();
    }

    function daytime(uint256 u, bool buy, uint256 amount) external {
        uint256 day = vm.getBlockTimestamp() / 1 days;
        vm.warp(day * 1 days + 16 hours > vm.getBlockTimestamp() ? day * 1 days + 16 hours : vm.getBlockTimestamp());
        settle();
        address who = users[u % users.length];
        vm.prank(who);
        try pool.swap(buy, buy ? bound(amount, 1e6, 2_000e6) : bound(amount, 1e16, 10e18), 0, vm.getBlockTimestamp()) { ++swaps; } catch {}
        if (amount % 3 == 0) vm.warp((day + 1) * 1 days + 2 hours);
    }

    function _share() internal view returns (uint256) {
        return pool.reserveStock() * pool.reserveQuote() * 1e12 / pool.totalShares() ** 2;
    }
}

contract InvariantTest is Base {
    function test_ActorReallyTrades() public {
        for (uint256 i; i < 60; ++i) actor.round(uint256(keccak256(abi.encode(i))));
        emit log_named_uint("settled", actor.settles());
        emit log_named_uint("fills", actor.fills());
        emit log_named_uint("cancelled", actor.cancels());
        assertGt(actor.settles(), 30);
        assertGt(actor.fills(), 60);
        assertGt(actor.cancels(), 0);
        invariant_BooksBalance();
        invariant_SettlingNeverFailsAndNeverCostsThePool();
    }

    Actor actor;
    address[] users;

    function setUp() public override {
        super.setUp();
        for (uint256 i; i < 4; ++i) {
            users.push(vm.addr(100 + i));
            _fund(users[i], 500e18, 200_000e6);
            stock.transfer(users[i], 500e18);
            usd.transfer(users[i], 200_000e6);
        }
        actor = new Actor(pool, oracle, stock, usd, users);
        oracle.push(200e18, block.timestamp);
        oracle.transferOwnership(address(actor));
        vm.prank(address(actor));
        oracle.acceptOwnership();
        targetContract(address(actor));
        users.push(lp);
        users.push(ann);
        users.push(bob);
    }

    /// Every token held is owed to someone, to the last unit.
    function invariant_BooksBalance() public view {
        (uint256 s, uint256 q) = (pool.reserveStock(), pool.reserveQuote());
        for (uint256 i; i < users.length; ++i) {
            (uint256 a, uint256 b) = pool.accounts(users[i]);
            (s, q) = (s + a, q + b);
        }
        for (uint256 i = pool.settled(); i < pool.queueLength(); ++i) {
            uint256 id = pool.queue(i);
            (,, uint128 bonds,,,) = pool.epochs(id);
            q += bonds;
            BatchPool.Order[] memory o = pool.ordersOf(id);
            for (uint256 j; j < o.length; ++j) {
                if (o[j].buy) q += (uint256(o[j].qty) * o[j].limit + 1e30 - 1) / 1e30;
                else s += o[j].qty;
            }
        }
        assertEq(stock.balanceOf(address(pool)), s, "stock");
        assertEq(usd.balanceOf(address(pool)), q, "quote");
        assertEq(pool.heldStock(), s, "held stock");
        assertEq(pool.heldQuote(), q, "held quote");
    }

    function invariant_SettlingNeverFailsAndNeverCostsThePool() public view {
        assertEq(actor.badSettle(), 0);
        assertEq(actor.worst(), 0);
    }

    function invariant_SharesAddUp() public view {
        uint256 t = pool.shares(address(0));
        for (uint256 i; i < users.length; ++i) t += pool.shares(users[i]);
        assertEq(t, pool.totalShares());
    }
}
