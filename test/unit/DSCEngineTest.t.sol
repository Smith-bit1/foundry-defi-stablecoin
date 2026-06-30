//SPDX-License-Identifier: MIT

pragma solidity ^0.8.19;

import {Test, console} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";

contract DSCEngineTest is Test {
    DeployDSC deployer;
    DSCEngine dscEngine;
    DecentralizedStableCoin dsc;
    HelperConfig helperConfig;
    address ethUsdPriceFeed;
    address btcUsdPriceFeed;
    address weth;
    address public USER = makeAddr("user");
    uint256 public constant AMOUNT_COLLATERAL = 10 ether;
    uint256 public constant STARTING_ERC20_BALANCE = 10 ether;

    function setUp() external {
        deployer = new DeployDSC();
        (dsc, dscEngine, helperConfig) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth,,) = helperConfig.activeNetworkConfig();

        ERC20Mock(weth).mint(USER, STARTING_ERC20_BALANCE);
    }

    ////////////////////////////Constructor Test//////////////////////////////

    address[] public tokenAddresses;
    address[] public priceFeedsaddresses;

    function testRivertsIfTokenLengthNoMatchPriceFeeds() public {
        tokenAddresses.push(weth);
        priceFeedsaddresses.push(ethUsdPriceFeed);
        priceFeedsaddresses.push(btcUsdPriceFeed);

        vm.expectRevert(DSCEngine.DSCEngine__TokenAndPriceFeedLengthMismatch.selector);
        new DSCEngine(tokenAddresses, priceFeedsaddresses, address(dsc));
    }

    ////////////////////////////Price Test//////////////////////////////

    function testGetUsdValue() external {
        uint256 ethAmount = 15e18;
        // 15 ETH * $2000/ETH = $30,000
        uint256 expectedUsdValue = 30_000e18;
        uint256 actualUsdValue = dscEngine.getUsdValue(weth, ethAmount);
        assertEq(expectedUsdValue, actualUsdValue);
        console.log("expectedUsdValue: ", expectedUsdValue);
        console.log("actualUsdValue: ", actualUsdValue);
    }

    function testGetTokenAmountFromUsd() public {
        uint256 usdAmount = 100 ether;
        // 2,000 / ETH , 100ether = 0.05ETH
        uint256 expectedweth = 0.05 ether;
        uint256 actualweth = dscEngine.gettokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedweth, actualweth);
    }

    ////////////////////////////Deposit Collateral Test//////////////////////////////

    function testRevertIfCollateraZero() external {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(dscEngine), AMOUNT_COLLATERAL);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscEngine.depositCollateral(address(weth), 0);
        vm.stopPrank();
    }

    function testRevertsWithUnapprovedCollateral() public {
        ERC20Mock ranToken = new ERC20Mock();
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NotAllowedToken.selector);
        dscEngine.depositCollateral(address(ranToken), AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    modifier depositcollateral() {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(dscEngine), AMOUNT_COLLATERAL);
        dscEngine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
        _;
    }

    function testCandepositCollateralAndGetAccountInfo() public depositcollateral {
        (uint256 totalDSCMinted, uint256 totalCollateralValueInUSD) = dscEngine.getAccountInformation(USER);
        uint256 expectedtotalDSCMinted = 0;
        uint256 expectedCollateralValueInUsd = dscEngine.getUsdValue(weth, AMOUNT_COLLATERAL);
        assertEq(totalDSCMinted, expectedtotalDSCMinted);
        assertEq(totalCollateralValueInUSD, expectedCollateralValueInUsd);
    }
}
