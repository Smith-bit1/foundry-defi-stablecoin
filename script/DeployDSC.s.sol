//SPDX-License-Identifier: MIT

pragma solidity ^0.8.19;

import {Script} from "forge-std/Script.sol";
import {DSCEngine} from "../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../src/DecentralizedStableCoin.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

contract DeployDSC is Script {
    address[] public tokenaddresses;
    address[] public priceFeedAddresses;

    function run() external returns (DecentralizedStableCoin, DSCEngine, HelperConfig) {
        HelperConfig helperconfig = new HelperConfig();
        (address wethUsdpriceFeed, address wbtcUsdpriceFeed, address weth, address wbtc, uint256 deployerKey) =
            helperconfig.activeNetworkConfig();
        tokenaddresses = [weth, wbtc];
        priceFeedAddresses = [wethUsdpriceFeed, wbtcUsdpriceFeed];
        vm.startBroadcast(deployerKey);
        DecentralizedStableCoin dsc = new DecentralizedStableCoin();
        DSCEngine dscengine = new DSCEngine(tokenaddresses, priceFeedAddresses, address(dsc));
        dsc.transferOwnership(address(dscengine));
        vm.stopBroadcast();

        return (dsc, dscengine, helperconfig);
    }
}
