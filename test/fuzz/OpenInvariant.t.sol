//SPDX-License-Identifier: MIT

//have our Invariants 


//what are the Invariants ? :: something that should always be true, no matter what

// 1. total supply should always be less than the total collateral value in the system
// 2. Getter viewers functions should never revert <- evergreen invariant

pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract OpenInvariantTest is StdInvariant, Test {
    DSCEngine dsce;
    DeployDSC deployer;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    address weth;
    address wbtc;


    function setUp() external {
        deployer = new DeployDSC();
        (dsc, dsce, config) = deployer.run();
        (,,weth, wbtc,) = config.activeNetworkConfig();
        targetContract(address(dsce));

    }
    function invariantProtocolMusHaveValueMorethanTotalSupply() public view {
        uint256 totalsupply = dsc.totalSupply(); 
        uint256 totalwethdeposited = IERC20(weth).balanceOf(address(dsce));
        uint256 totalwbtcdeposited = IERC20(wbtc).balanceOf(address(dsce));

        uint256 wethvalue = dsce.getUsdValue(weth, totalwethdeposited);
        uint256 wbtcvalue = dsce.getUsdValue(wbtc, totalwbtcdeposited);


        assert((wethvalue + wbtcvalue) >= totalsupply);
    }

}