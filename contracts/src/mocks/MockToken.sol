// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Play money. Worth nothing, and anyone can take some once a day.
contract MockToken is ERC20 {
    uint8 private immutable _decimals;
    uint256 public immutable faucetAmount;
    mapping(address => uint256) public nextFaucet;

    error TooSoon();

    constructor(string memory name_, string memory symbol_, uint8 decimals_, uint256 faucetAmount_, address to, uint256 supply) ERC20(name_, symbol_) {
        _decimals = decimals_;
        faucetAmount = faucetAmount_;
        _mint(to, supply);
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function faucet() external {
        if (block.timestamp < nextFaucet[msg.sender]) revert TooSoon();
        nextFaucet[msg.sender] = block.timestamp + 1 days;
        _mint(msg.sender, faucetAmount);
    }
}

contract MockStock is MockToken {
    constructor(address to, uint256 supply) MockToken("Mock NVIDIA (test, no value)", "mNVDA", 18, 25e18, to, supply) {}
}

contract MockUSDC is MockToken {
    constructor(address to, uint256 supply) MockToken("Mock Dollar (test, no value)", "mUSD", 6, 5_000e6, to, supply) {}
}
