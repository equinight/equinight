// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Base} from "./Base.t.sol";
import {ClearingMath} from "../src/ClearingMath.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {BatchPool} from "../src/BatchPool.sol";
import {console} from "forge-std/console.sol";

contract VectorsTest is Base {
    bytes data;

    function _w(bytes memory d, uint256 i) internal pure returns (uint256 v) {
        assembly { v := mload(add(add(d, 32), mul(i, 32))) }
    }

    function test_ClearingMatchesPythonExactly() public {
        bytes memory d = vm.readFileBinary("contracts/test/data/books.bin");
        uint256 cases = _w(d, 0);
        uint256 c = 1;
        for (uint256 t; t < cases; ++t) c = _book(d, c);
        assertEq(c * 32, d.length);
        assertEq(cases, 1500);
    }

    function _book(bytes memory d, uint256 c) internal pure returns (uint256) {
        uint256 n = _w(d, c);
        uint256[] memory l = new uint256[](n);
        uint256[] memory q = new uint256[](n);
        bool[] memory b = new bool[](n);
        for (uint256 i; i < n; ++i) (l[i], q[i], b[i]) = (_w(d, c + 5 + i * 3), _w(d, c + 6 + i * 3), _w(d, c + 7 + i * 3) == 1);
        ClearingMath.Result memory r = ClearingMath.clear(l, q, b, _w(d, c + 1), _w(d, c + 2), _w(d, c + 3), _w(d, c + 4));
        c += 5 + n * 3;
        assertEq(r.price, _w(d, c), "price");
        assertEq(r.bidQty, _w(d, c + 1), "bidQty");
        assertEq(r.bidFill, _w(d, c + 2), "bidFill");
        assertEq(r.askQty, _w(d, c + 3), "askQty");
        assertEq(r.askFill, _w(d, c + 4), "askFill");
        return c + 5;
    }

    function test_ClockMatchesEverySessionInTheCalendar() public {
        bytes memory d = vm.readFileBinary("contracts/test/data/calendar.bin");
        SessionClock k = new SessionClock(address(this));
        (uint256 first, uint256 last, uint256 c) = (_w(d, 0), _w(d, 1), 2);
        for (uint256 kind = 1; kind < 3; ++kind) {
            uint256[] memory list = new uint256[](_w(d, c++));
            for (uint256 i; i < list.length; ++i) list[i] = _w(d, c++);
            k.setDays(list, SessionClock.Day(kind));
        }
        uint256 n = _w(d, c++);
        uint256 seen;
        for (uint256 day = first; day <= last; ++day) {
            (uint256 o, uint256 e) = k.session(day);
            if (o == 0) continue;
            assertEq(o, _w(d, c + seen * 2));
            assertEq(e, _w(d, c + seen * 2 + 1));
            assertTrue(k.overlaps(o, o + 1) && k.overlaps(e - 1, e) && !k.overlaps(e, e + 180) && !k.overlaps(o - 180, o) && k.overlaps(o - 1, o + 1));
            ++seen;
        }
        assertEq(seen, n);
        assertGt(n, 500);
    }

    /// A real Tesla weekend, epoch by epoch, commit to settle, against the simulator's own reserves.
    function test_RealNightMatchesSimulator() public {
        data = vm.readFileBinary("contracts/test/data/night.bin");
        bytes memory d = data;
        vm.warp(_w(d, 0) - 900);
        _deploy(900, 720);
        usd.transfer(lp, 1e12);
        _fund(lp, _w(d, 1), _w(d, 2));
        vm.prank(lp);
        pool.addLiquidity(_w(d, 1), _w(d, 2), 0);
        _fund(ann, 5_000e18, 5_000_000e6);
        uint256 steps = _w(d, 3);
        uint256 c = 4;
        uint256 worst;
        for (uint256 t; t < steps; ++t) {
            vm.warp(_w(d, 0) + t * 900);
            uint256 n = _w(d, c + 1);
            for (uint256 i; i < n; ++i) _commit(ann, _w(d, c + 2 + i * 3) == 1, _w(d, c + 3 + i * 3), _w(d, c + 4 + i * 3), 5_000e6);
            _toReveal();
            for (uint256 i; i < n; ++i) _reveal(ann, _w(d, c + 2 + i * 3) == 1, _w(d, c + 3 + i * 3), _w(d, c + 4 + i * 3));
            _toEnd();
            oracleOwnerPush(_w(d, c));
            if (n != 0) {
                uint256 k = _k();
                pool.settle();
                assertGe(_k(), k);
            }
            c += 2 + n * 3;
            worst = _max(worst, _max(_off(pool.reserveStock(), _w(d, c)), _off(pool.reserveQuote(), _w(d, c + 1))));
            c += 2;
        }
        assertEq(c * 32, d.length);
        console.log("epochs", steps, "worst difference, parts per billion", worst);
        assertLt(worst, 1000); // one part in a million over the whole weekend, from whole micro-dollars
    }

    function oracleOwnerPush(uint256 p) internal {
        oracle.push(p, block.timestamp);
    }

    function _off(uint256 a, uint256 b) internal pure returns (uint256) {
        return (a > b ? a - b : b - a) * 1e9 / b;
    }

    function _max(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a : b;
    }
}
