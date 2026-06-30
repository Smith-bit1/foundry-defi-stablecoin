//SPDX-License-Identifier: MIT

//have our Invariants 


//what are the Invariants ? :: something that should always be true, no matter what

// 1. total supply should always be less than the total collateral value in the system
// 2. Getter viewers functions should never revert <- evergreen invariant

pragma solidity ^0.8.19;

import {Test, console} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Handler} from "./Handler.t.sol";

contract InvariantTest is StdInvariant, Test {
    DSCEngine dsce;
    DeployDSC deployer;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    address weth;
    address wbtc;
    Handler handler;


    function setUp() external {
        deployer = new DeployDSC();
        (dsc, dsce, config) = deployer.run();
        (,,weth, wbtc,) = config.activeNetworkConfig();
        handler = new Handler(dsce, dsc);
        targetContract(address(handler));

    }
    function invariantProtocolMusHaveValueMorethanTotalSupply() public view {
        uint256 totalsupply = dsc.totalSupply(); 
        uint256 totalwethdeposited = IERC20(weth).balanceOf(address(dsce));
        uint256 totalwbtcdeposited = IERC20(wbtc).balanceOf(address(dsce));

        uint256 wethvalue = dsce.getUsdValue(weth, totalwethdeposited);
        uint256 wbtcvalue = dsce.getUsdValue(wbtc, totalwbtcdeposited);
        console.log("weth  value:", wethvalue);
        console.log("wbtc value:", wbtcvalue);
        console.log("total supply:", totalsupply);
        console.log("time mint is called: ", handler.TimeMintisCalled());



        assert((wethvalue + wbtcvalue) >= totalsupply);
    }

    function invariant_GettershouldNotRevert() public {
        dsce.getLiquidationBonus();
        dsce.getPrecision();
    }

}