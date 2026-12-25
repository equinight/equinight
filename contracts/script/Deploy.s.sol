// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockStock, MockUSDC} from "../src/mocks/MockToken.sol";
import {SessionClock} from "../src/SessionClock.sol";
import {OracleAdapter, IPriceFeed, IStockToken} from "../src/OracleAdapter.sol";
import {BatchPool} from "../src/BatchPool.sol";

/// Puts the practice market on Robinhood Chain testnet: two worthless tokens, the clock, the price history and the pool.
/// Refuses any other chain. Signs with a Foundry keystore (--account), so no private key is typed into a file.
/// KEEPER: the server address allowed to report prices. PRICE: NVIDIA's price now, in millionths of a dollar.
contract Deploy is Script {
    uint256 constant POOL_SIDE = 500_000; // dollars on each side

    function run() external {
        require(block.chainid == 46630, "this script is for Robinhood Chain testnet");
        address keeper = vm.envAddress("KEEPER");
        uint256 price = vm.envUint("PRICE");
        require(keeper != address(0) && keeper != msg.sender, "bad keeper");
        require(price > 10e6 && price < 5000e6, "price looks wrong");
        string memory days_ = vm.readFile("contracts/test/data/special-days.json");
        uint256[] memory holidays = vm.parseJsonUintArray(days_, ".holidays");
        uint256[] memory early = vm.parseJsonUintArray(days_, ".early");
        uint256 stockIn = POOL_SIDE * 1e24 / price;
        uint256 quoteIn = POOL_SIDE * 1e6;

        vm.startBroadcast();
        MockStock stock = new MockStock(msg.sender, 1_000_000e18);
        MockUSDC quote = new MockUSDC(msg.sender, 100_000_000e6);
        SessionClock clock = new SessionClock(msg.sender);
        OracleAdapter oracle = new OracleAdapter(msg.sender, keeper, IPriceFeed(address(0)), IStockToken(address(0)));
        BatchPool pool = new BatchPool(
            IERC20(address(stock)),
            IERC20(address(quote)),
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
                minOrder: 10e6,
                capStock: 0,
                capQuote: 0
            }),
            msg.sender,
            new address[](0)
        );
        clock.setDays(holidays, SessionClock.Day.Holiday);
        clock.setDays(early, SessionClock.Day.EarlyClose);
        stock.approve(address(pool), stockIn);
        quote.approve(address(pool), quoteIn);
        pool.deposit(stockIn, quoteIn);
        pool.addLiquidity(stockIn, quoteIn, 0);
        // The keeper nudges the pool to the real price during the day, so a quiet test market doesn't go stale.
        stock.transfer(keeper, 20_000e18);
        quote.transfer(keeper, 3_000_000e6);
        if (keeper.balance < 0.002 ether) payable(keeper).transfer(0.005 ether);
        vm.stopBroadcast();

        console2.log("pool", address(pool));
        console2.log("keeper", keeper);
    }
}
