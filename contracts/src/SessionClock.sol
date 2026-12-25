// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @title When the US main stock session is open
/// @notice Weekdays 09:30 to 16:00 New York time, daylight saving included. The owner can only mark holidays and early closes.
contract SessionClock is Ownable2Step {
    enum Day { Normal, Holiday, EarlyClose } // early close is 13:00

    mapping(uint256 day => Day) public special; // day = New York calendar date, counted from 1970-01-01

    event DaySet(uint256 indexed day, Day kind);

    constructor(address owner_) Ownable(owner_) {}

    function setDays(uint256[] calldata list, Day kind) external onlyOwner {
        for (uint256 i; i < list.length; ++i) {
            special[list[i]] = kind;
            emit DaySet(list[i], kind);
        }
    }

    /// @notice Main session on one New York date as unix times; both zero when there is none.
    function session(uint256 day) public view returns (uint256 open, uint256 close) {
        uint256 w = (day + 4) % 7; // 0 is Sunday
        Day kind = special[day];
        if (w == 0 || w == 6 || kind == Day.Holiday) return (0, 0);
        uint256 midnight = day * 1 days + (isDst(day) ? 4 hours : 5 hours);
        return (midnight + 9 hours + 30 minutes, midnight + (kind == Day.EarlyClose ? 13 hours : 16 hours));
    }

    /// @notice True when any part of [from, to) falls inside a main session.
    function overlaps(uint256 from, uint256 to) public view returns (bool) {
        uint256 last = (to - 4 hours) / 1 days;
        for (uint256 d = (from - 5 hours) / 1 days; d <= last; ++d) {
            (uint256 open, uint256 close) = session(d);
            if (open < to && close > from) return true;
        }
        return false;
    }

    function isMainOpen() external view returns (bool) {
        return overlaps(block.timestamp, block.timestamp + 1);
    }

    /// @notice Daylight saving on a date: second Sunday of March up to the first Sunday of November.
    function isDst(uint256 day) public pure returns (bool) {
        // civil-from-days (Howard Hinnant); valid for every date after 1970
        uint256 z = day + 719468;
        uint256 doe = z % 146097;
        uint256 yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
        uint256 doy = doe - (365 * yoe + yoe / 4 - yoe / 100); // 0 is March 1
        uint256 march1 = day - doy;
        uint256 start = march1 + (7 - (march1 + 4) % 7) % 7 + 7;
        uint256 nov1 = march1 + 245;
        uint256 end = nov1 + (7 - (nov1 + 4) % 7) % 7;
        return day >= start && day < end;
    }
}
