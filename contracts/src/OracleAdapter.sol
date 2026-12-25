// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

interface IPriceFeed {
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80);
}

interface IStockToken {
    function oraclePaused() external view returns (bool);
}

/// @title Outside prices, kept as a history
/// @notice An epoch always uses the first price observed at or after its reveal window closed. Nobody who calls settle
/// can pick a better one, and a price can never be inserted before an existing one.
/// With a guard feed set, no reported price, not even the owner's, may be far from it. The feed itself is too slow at night
/// to settle a batch with. If it is silent, wrong or paused, nothing is accepted and open batches cancel with money back.
contract OracleAdapter is Ownable2Step {
    struct Round {
        uint64 at;
        uint192 price;
    }

    uint256 public constant MAX_AGE = 60; // a price must be pushed within a minute of being observed
    uint256 public constant MAX_MOVE_BPS = 2000; // from the anchor; bigger jumps need the owner
    uint256 public constant ANCHOR_AGE = 1 hours; // the anchor follows the price at most this often, so small steps can't add up fast
    uint256 public constant MAX_PRICE = 1 << 112;
    uint256 public constant GUARD_BPS = 1000;
    uint256 public constant GUARD_AGE = 5 days; // the feed rests over long weekends

    IPriceFeed public immutable guard;
    IStockToken public immutable stock;
    uint256 private immutable _guardUnit;

    address public reporter;
    Round[] private _rounds;
    Round public anchor;

    event ReporterSet(address reporter);
    event Pushed(uint256 indexed round, uint256 price, uint256 at);

    error NotReporter();
    error BadTime();
    error BadPrice();
    error MoveTooBig();
    error BadGuard();
    error GuardSilent();
    error FarFromGuard();

    constructor(address owner_, address reporter_, IPriceFeed guard_, IStockToken stock_) Ownable(owner_) {
        if ((address(guard_) == address(0)) != (address(stock_) == address(0))) revert BadGuard();
        (guard, stock) = (guard_, stock_);
        _guardUnit = address(guard_) == address(0) ? 0 : 10 ** guard_.decimals();
        reporter = reporter_;
        emit ReporterSet(reporter_);
    }

    function setReporter(address reporter_) external onlyOwner {
        reporter = reporter_;
        emit ReporterSet(reporter_);
    }

    function push(uint256 price, uint256 at) external {
        if (msg.sender != reporter && msg.sender != owner()) revert NotReporter();
        if (price == 0 || price > MAX_PRICE) revert BadPrice();
        if (at > block.timestamp || block.timestamp - at > MAX_AGE) revert BadTime();
        _checkGuard(price);
        uint256 n = _rounds.length;
        if (n != 0) {
            Round memory last = _rounds[n - 1];
            if (at <= last.at) revert BadTime();
            if (msg.sender != owner()) {
                if (at >= anchor.at + ANCHOR_AGE) anchor = Round(uint64(at), last.price);
                uint256 from = anchor.price;
                uint256 move = price > from ? price - from : from - price;
                if (move * 10_000 > from * MAX_MOVE_BPS) revert MoveTooBig();
            }
        }
        if (n == 0 || msg.sender == owner()) anchor = Round(uint64(at), uint192(price));
        _rounds.push(Round(uint64(at), uint192(price)));
        emit Pushed(n, price, at);
    }

    function _checkGuard(uint256 price) private view {
        if (address(guard) == address(0)) return;
        if (stock.oraclePaused()) revert GuardSilent();
        (, int256 answer,, uint256 at,) = guard.latestRoundData();
        if (answer <= 0 || at > block.timestamp || block.timestamp - at > GUARD_AGE) revert GuardSilent();
        uint256 ref = uint256(answer) * 1e18 / _guardUnit;
        if ((price > ref ? price - ref : ref - price) * 10_000 > ref * GUARD_BPS) revert FarFromGuard();
    }

    function firstAtOrAfter(uint256 t) external view returns (bool found, uint256 price, uint256 at) {
        uint256 lo;
        uint256 hi = _rounds.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (_rounds[mid].at >= t) hi = mid;
            else lo = mid + 1;
        }
        if (lo == _rounds.length) return (false, 0, 0);
        return (true, _rounds[lo].price, _rounds[lo].at);
    }

    function latest() external view returns (uint256 price, uint256 at) {
        uint256 n = _rounds.length;
        if (n != 0) (price, at) = (_rounds[n - 1].price, _rounds[n - 1].at);
    }

    function rounds() external view returns (uint256) {
        return _rounds.length;
    }
}
