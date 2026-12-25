// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";
import {BatchPool} from "../src/BatchPool.sol";

interface INamed {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
    function description() external view returns (string memory);
}

/// The mainnet pilot: real NVIDIA token, real USDG, one wallet, small caps. Moves no money: the wallet deposits later by itself.
/// KEEPER: the server address that reports prices. WALLET: the only address that may deposit.
contract Pilot is Script {
    address constant STOCK = 0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC;
    address constant USDG = 0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168;
    address constant FEED = 0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15;

    function run() external {
        require(block.chainid == 4663, "this script is for Robinhood Chain mainnet");
        address keeper = vm.envAddress("KEEPER");
        address wallet = vm.envAddress("WALLET");
        require(keeper != address(0) && wallet != address(0) && keeper != wallet && keeper != msg.sender, "bad addresses");
        require(wallet.code.length == 0 || wallet.code.length == 23, "the wallet is a contract");
        require(_same(INamed(STOCK).symbol(), "NVDA") && INamed(STOCK).decimals() == 18, "not the NVIDIA token");
        require(_same(INamed(USDG).symbol(), "USDG") && INamed(USDG).decimals() == 6, "not USDG");
        require(_same(INamed(FEED).description(), "RHNVDA / USD"), "not the NVIDIA feed");
        string memory days_ = vm.readFile("contracts/test/data/special-days.json");
        uint256[] memory holidays = vm.parseJsonUintArray(days_, ".holidays");
        uint256[] memory early = vm.parseJsonUintArray(days_, ".early");
        address[] memory members = new address[](1);
        members[0] = wallet;

        vm.startBroadcast();
        SessionClock clock = new SessionClock(msg.sender);
        clock.setDays(holidays, SessionClock.Day.Holiday);
        clock.setDays(early, SessionClock.Day.EarlyClose);
        OracleAdapter oracle = new OracleAdapter(msg.sender, keeper, IPriceFeed(FEED), IStockToken(STOCK));
        BatchPool pool = new BatchPool(
            IERC20(STOCK),
            IERC20(USDG),
            clock,
            oracle,
            BatchPool.Config({
                epoch: 180,
                commitWindow: 120,
                priceWait: 600,
                feeBps: 27,
                swapFeeBps: 30,
                bandBps: 500,
                bondBps: 100,
                minOrder: 1e6,
                capStock: 3e18,
                capQuote: 400e6
            }),
            msg.sender,
            members
        );
        vm.stopBroadcast();

        require(pool.membersOnly() && pool.member(wallet) && !pool.member(msg.sender) == (wallet != msg.sender), "wallet list");
        console2.log("pool", address(pool));
        console2.log("oracle", address(oracle));
        console2.log("clock", address(clock));
    }

    function _same(string memory a, string memory b) private pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
