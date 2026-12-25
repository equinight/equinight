// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @title One clearing price for a set of limit orders and the pool
/// @notice At price p the pool sells (x - y/p) / 2 of the stock (FM-AMM, arXiv 2307.02074), so x*y never falls.
/// Prices are raw quote units * SCALE / raw stock units: with an 18-decimal stock and 6-decimal dollars, $1 is 1e18.
/// @dev sim/clear_int.py is the same function in Python, integer for integer. Callers keep x, y and prices at or below
/// 2^112 and the sum of all quantities below 2^116 (fifty orders of 2^110), which keeps every product inside 256 bits.
library ClearingMath {
    uint256 internal constant SCALE = 1e30;

    struct Result {
        uint256 price;
        uint256 bidQty; // stock wanted by buyers whose limit is at or above the price
        uint256 bidFill; // how much of it is filled, shared pro rata
        uint256 askQty;
        uint256 askFill;
    }

    /// @return s stock the pool sells at p (negative: buys), rounded towards zero
    function poolSells(uint256 x, uint256 y, uint256 p) internal pure returns (int256 s) {
        unchecked {
            uint256 up = (y * SCALE + p - 1) / p;
            if (x >= up) return int256((x - up) / 2);
            uint256 down = (y * SCALE) / p;
            return down > x ? -int256((down - x) / 2) : int256(0);
        }
    }

    function clear(uint256[] memory limit, uint256[] memory qty, bool[] memory buy, uint256 x, uint256 y, uint256 lo, uint256 hi)
        internal
        pure
        returns (Result memory r)
    {
        unchecked {
            uint256 n = limit.length;
            // Excess demand only falls as the price rises. below = highest limit with excess >= 0, above = lowest with excess < 0.
            uint256 below;
            uint256 above = type(uint256).max;
            for (uint256 i; i < n; ++i) {
                uint256 l = limit[i];
                if (l <= below || l >= above) continue;
                if (_net(limit, qty, buy, l) >= poolSells(x, y, l)) below = l;
                else above = l;
            }
            // Between those two limits the set of active orders is constant, so the price has a closed form.
            int256 d;
            for (uint256 i; i < n; ++i) {
                if (buy[i]) {
                    if (limit[i] > below) d += int256(qty[i]);
                } else if (limit[i] <= below) {
                    d -= int256(qty[i]);
                }
            }
            int256 left = int256(x) - 2 * d;
            uint256 p = left > 0 ? (y * SCALE) / uint256(left) : (above == type(uint256).max ? below : above);
            if (p < below) p = below;
            if (p > above) p = above;
            if (p < lo) p = lo;
            if (p > hi) p = hi;
            r.price = p;

            for (uint256 i; i < n; ++i) {
                if (buy[i]) {
                    if (limit[i] >= p) r.bidQty += qty[i];
                } else if (limit[i] <= p) {
                    r.askQty += qty[i];
                }
            }
            int256 s = poolSells(x, y, p);
            if (s >= 0) {
                r.bidFill = _min(r.bidQty, r.askQty + uint256(s));
                r.askFill = _min(r.askQty, r.bidQty);
            } else {
                r.askFill = _min(r.askQty, r.bidQty + uint256(-s));
                r.bidFill = _min(r.bidQty, r.askQty);
            }
        }
    }

    function _net(uint256[] memory limit, uint256[] memory qty, bool[] memory buy, uint256 p) private pure returns (int256 d) {
        unchecked {
            uint256 n = limit.length;
            for (uint256 i; i < n; ++i) {
                if (buy[i]) {
                    if (limit[i] >= p) d += int256(qty[i]);
                } else if (limit[i] <= p) {
                    d -= int256(qty[i]);
                }
            }
        }
    }

    function _min(uint256 a, uint256 b) private pure returns (uint256) {
        return a < b ? a : b;
    }
}
