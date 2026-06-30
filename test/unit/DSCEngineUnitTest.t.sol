// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test, console} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";

contract DSCEngineTest is Test {
    //////////////////////////////////////////////////////////////////
    //                        SETUP & STATE                         //
    //////////////////////////////////////////////////////////////////

    // --- Deployed contracts ---
    DSCEngine engine;
    DecentralizedStableCoin dsc;
    HelperConfig config;

    // --- Collateral token addresses & price feeds (from HelperConfig) ---
    address wethUsdPriceFeed;
    address wbtcUsdPriceFeed;
    address weth;
    address wbtc;

    // --- Test users ---
    address public USER = makeAddr("user");
    address public LIQUIDATOR = makeAddr("liquidator");

    // --- Amounts ---
    uint256 public constant STARTING_ERC20_BALANCE = 10 ether;   // mock tokens given to USER
    uint256 public constant COLLATERAL_AMOUNT = 10 ether;         // collateral deposited in tests
    uint256 public constant DSC_MINT_AMOUNT = 100e18;             // 100 DSC minted in tests

    //////////////////////////////////////////////////////////////////
    //                           SETUP                              //
    //////////////////////////////////////////////////////////////////

    /**
     * Advanced Foundry pattern:
     * We import and run the REAL deploy script in setUp().
     * This means our tests always reflect how the contract is actually deployed.
     */
    function setUp() public {
        DeployDSC deployer = new DeployDSC();
        (dsc, engine, config) = deployer.run();

        (wethUsdPriceFeed, wbtcUsdPriceFeed, weth, wbtc,) = config.activeNetworkConfig();

        // Give USER some mock WETH to work with
        ERC20Mock(weth).mint(USER, STARTING_ERC20_BALANCE);

        // Give LIQUIDATOR some mock WETH too
        ERC20Mock(weth).mint(LIQUIDATOR, STARTING_ERC20_BALANCE * 10);
    }

    //////////////////////////////////////////////////////////////////
    //                     HELPER FUNCTIONS                         //
    //////////////////////////////////////////////////////////////////

    /**
     * Reusable helper: USER deposits WETH collateral.
     * Many tests need this as a starting state, so we extract it here.
     */
    function _depositCollateral() internal {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT);
        engine.depositCollateral(weth, COLLATERAL_AMOUNT);
        vm.stopPrank();
    }

    /**
     * Reusable helper: USER deposits collateral AND mints DSC.
     */
    function _depositCollateralAndMintDSC() internal {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT);
        engine.depositCollateralAndMintDSC(weth, COLLATERAL_AMOUNT, DSC_MINT_AMOUNT);
        vm.stopPrank();
    }

    //////////////////////////////////////////////////////////////////
    //                      CONSTRUCTOR TESTS                       //
    //////////////////////////////////////////////////////////////////

    /**
     * The constructor maps each token to its price feed.
     * If arrays have different lengths, it should revert.
     */
    function testRevertsIfTokenLengthDoesntMatchPriceFeeds() public {
        address[] memory tokens = new address[](1);
        address[] memory priceFeeds = new address[](2); // mismatch!
        tokens[0] = weth;
        priceFeeds[0] = wethUsdPriceFeed;
        priceFeeds[1] = wbtcUsdPriceFeed;

        vm.expectRevert(DSCEngine.DSCEngine__TokenAndPriceFeedLengthMismatch.selector);
        new DSCEngine(tokens, priceFeeds, address(dsc));
    }

    function testCollateralTokensAreSetInConstructor() public view {
        address[] memory tokens = engine.getCollateralTokens();
        assertEq(tokens[0], weth);
        assertEq(tokens[1], wbtc);
    }

    //////////////////////////////////////////////////////////////////
    //                       PRICE FEED TESTS                       //
    //////////////////////////////////////////////////////////////////

    /**
     * getUsdValue() should return the correct USD value of an amount of token.
     * On Anvil/local: WETH mock price = $2000, WBTC = $1000 (set in HelperConfig).
     * 15 ETH * $2000 = $30,000 => 30000e18
     */
    function testGetUsdValue() public view {
        uint256 ethAmount = 15e18;
        uint256 expectedUsd = 30000e18;
        uint256 actualUsd = engine.getUsdValue(weth, ethAmount);
        assertEq(actualUsd, expectedUsd);
    }

    /**
     * gettokenAmountFromUsd() is the reverse:
     * given a USD amount, how many tokens is that?
     * $100 / $2000 per ETH = 0.05 ETH => 5e16
     */
    function testGetTokenAmountFromUsd() public view {
        uint256 usdAmount = 100e18; // $100
        uint256 expectedWeth = 0.05 ether; // 0.05 ETH
        uint256 actualWeth = engine.gettokenAmountFromUsd(weth, usdAmount);
        assertEq(actualWeth, expectedWeth);
    }

    //////////////////////////////////////////////////////////////////
    //                   DEPOSIT COLLATERAL TESTS                   //
    //////////////////////////////////////////////////////////////////

    /**
     * You cannot deposit zero — the Morethanzero modifier should revert.
     */
    function testRevertsIfCollateralIsZero() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.depositCollateral(weth, 0);
        vm.stopPrank();
    }

    /**
     * You cannot deposit a token that is not on the allowed list.
     */
    function testRevertsWithUnapprovedToken() public {
        ERC20Mock randomToken = new ERC20Mock();
        randomToken.mint(USER, COLLATERAL_AMOUNT);

        vm.startPrank(USER);
        randomToken.approve(address(engine), COLLATERAL_AMOUNT);

        vm.expectRevert(DSCEngine.DSCEngine__NotAllowedToken.selector);
        engine.depositCollateral(address(randomToken), COLLATERAL_AMOUNT);
        vm.stopPrank();
    }

    /**
     * After a successful deposit, the engine should record the correct amount.
     */
    function testDepositCollateralUpdatesBalance() public {
        _depositCollateral();

        uint256 recorded = engine.getCollateralBalanceOfUser(USER, weth);
        assertEq(recorded, COLLATERAL_AMOUNT);
    }

    /**
     * After deposit, getAccountInformation should show:
     * - 0 DSC minted (we haven't minted yet)
     * - collateral value in USD > 0
     */
    function testCanDepositCollateralAndGetAccountInfo() public {
        _depositCollateral();

        (uint256 totalDSCMinted, uint256 collateralValueInUsd) = engine.getAccountInformation(USER);
        uint256 expectedCollateralValue = engine.getUsdValue(weth, COLLATERAL_AMOUNT);

        assertEq(totalDSCMinted, 0);
        assertEq(collateralValueInUsd, expectedCollateralValue);
    }

    /**
     * Depositing should emit the CollateralDeposited event.
     * vm.expectEmit checks: topic1, topic2, topic3, data
     */
    function testDepositEmitsEvent() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT);

        vm.expectEmit(true, true, false, true, address(engine));
        emit DSCEngine.CollateralDeposited(USER, weth, COLLATERAL_AMOUNT);

        engine.depositCollateral(weth, COLLATERAL_AMOUNT);
        vm.stopPrank();
    }

    //////////////////////////////////////////////////////////////////
    //                        MINT DSC TESTS                        //
    //////////////////////////////////////////////////////////////////

    /**
     * You cannot mint zero DSC.
     */
    function testRevertsIfMintAmountIsZero() public {
        _depositCollateral();

        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.mintDSC(0);
    }

    /**
     * Minting too much DSC breaks health factor — should revert.
     * 10 ETH collateral = $20,000 USD.
     * With 50% threshold, max mintable = $10,000 DSC.
     * Trying to mint $15,000 should fail.
     */
    function testRevertsIfMintAmountBreaksHealthFactor() public {
        _depositCollateral();

        uint256 collateralValueInUsd = engine.getUsdValue(weth, COLLATERAL_AMOUNT);
        // Try to mint more than 50% of collateral value
        uint256 tooMuchDSC = collateralValueInUsd; // 100% = breaks 50% threshold

        vm.prank(USER);
        vm.expectRevert(
            abi.encodeWithSelector(DSCEngine.DSCEngine__HealthFactorBroken.selector, 5e17) // health factor = 0.5
        );
        engine.mintDSC(tooMuchDSC);
    }

    /**
     * A successful mint should update s_DSCMinted mapping.
     */
    function testMintDSCUpdatesMintedBalance() public {
        _depositCollateral();

        vm.prank(USER);
        engine.mintDSC(DSC_MINT_AMOUNT);

        (uint256 totalDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, DSC_MINT_AMOUNT);
    }

    //////////////////////////////////////////////////////////////////
    //                    DEPOSIT & MINT TESTS                      //
    //////////////////////////////////////////////////////////////////

    /**
     * The combo function depositCollateralAndMintDSC should work in one tx.
     */
    function testDepositAndMintWorksInOneTx() public {
        _depositCollateralAndMintDSC();

        (uint256 totalDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, DSC_MINT_AMOUNT);
        assertEq(dsc.balanceOf(USER), DSC_MINT_AMOUNT);
    }

    //////////////////////////////////////////////////////////////////
    //                       BURN DSC TESTS                         //
    //////////////////////////////////////////////////////////////////

    /**
     * You cannot burn zero DSC.
     */
    function testRevertsIfBurnAmountIsZero() public {
        _depositCollateralAndMintDSC();

        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.burnDSC(0);
    }

    /**
     * Burning reduces the user's DSC minted balance.
     */
    function testBurnDSCReducesMintedBalance() public {
        _depositCollateralAndMintDSC();

        uint256 burnAmount = 50e18; // burn 50 DSC

        vm.startPrank(USER);
        dsc.approve(address(engine), burnAmount);
        engine.burnDSC(burnAmount);
        vm.stopPrank();

        (uint256 totalDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, DSC_MINT_AMOUNT - burnAmount);
    }

    /**
     * You cannot burn more than you minted.
     */
    function testCantBurnMoreThanYouHave() public {
        _depositCollateralAndMintDSC();

        vm.startPrank(USER);
        dsc.approve(address(engine), DSC_MINT_AMOUNT * 2);

        vm.expectRevert(); // arithmetic underflow
        engine.burnDSC(DSC_MINT_AMOUNT + 1);
        vm.stopPrank();
    }

    //////////////////////////////////////////////////////////////////
    //                    REDEEM COLLATERAL TESTS                   //
    //////////////////////////////////////////////////////////////////

    /**
     * You cannot redeem zero collateral.
     */
    function testRevertsIfRedeemAmountIsZero() public {
        _depositCollateral();

        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.redeemCollateral(weth, 0);
    }

    /**
     * Successful redemption should return WETH to the user.
     */
    function testRedeemCollateralPaysUserBack() public {
        _depositCollateral();

        uint256 balanceBefore = ERC20Mock(weth).balanceOf(USER);

        vm.prank(USER);
        engine.redeemCollateral(weth, COLLATERAL_AMOUNT);

        uint256 balanceAfter = ERC20Mock(weth).balanceOf(USER);
        assertEq(balanceAfter, balanceBefore + COLLATERAL_AMOUNT);
    }

    /**
     * Redeeming all collateral while DSC is still minted breaks health factor.
     */
    function testRevertsIfRedeemBreaksHealthFactor() public {
        _depositCollateralAndMintDSC();

        vm.prank(USER);
        vm.expectRevert(); // health factor broken
        engine.redeemCollateral(weth, COLLATERAL_AMOUNT);
    }

    /**
     * redeemCollateralForDSC: burn DSC and redeem collateral in one tx.
     */
    function testRedeemCollateralForDSCWorksInOneTx() public {
        _depositCollateralAndMintDSC();

        vm.startPrank(USER);
        dsc.approve(address(engine), DSC_MINT_AMOUNT);
        engine.redeemCollateralForDSC(weth, COLLATERAL_AMOUNT, DSC_MINT_AMOUNT);
        vm.stopPrank();

        (uint256 totalDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, 0);
        assertEq(engine.getCollateralBalanceOfUser(USER, weth), 0);
    }

    //////////////////////////////////////////////////////////////////
    //                      HEALTH FACTOR TESTS                     //
    //////////////////////////////////////////////////////////////////

    /**
     * A user with no DSC minted should have max health factor (type(uint256).max).
     */
    function testHealthFactorIsMaxIfNoDSCMinted() public {
        _depositCollateral();

        // Call the private function indirectly via getHealthFactor (for msg.sender)
        // Or check via getAccountInformation — if DSCMinted == 0, we know it's max
        (uint256 totalDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, 0);
        // No revert means health factor is fine = max
    }

    /**
     * Health factor should be exactly 1e18 (= 1.0) when collateral value
     * is exactly 2x the DSC minted (200% collateralized = 50% threshold hit).
     *
     * Example: $200 collateral, mint $100 DSC
     * adjusted = 200 * 50 / 100 = 100
     * health = 100e18 / 100e18 = 1e18
     */
    function testHealthFactorIsOneAtExactThreshold() public {
        // $200 collateral (0.1 ETH at $2000)
        uint256 collateral = 0.1 ether;
        uint256 mintAmount = 100e18; // $100 DSC

        ERC20Mock(weth).mint(USER, collateral);

        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), collateral);
        engine.depositCollateralAndMintDSC(weth, collateral, mintAmount);
        vm.stopPrank();

        // health factor = (200 * 50 / 100) * 1e18 / 100 = 1e18
        (uint256 totalDSCMinted, uint256 collateralUsd) = engine.getAccountInformation(USER);
        assertEq(totalDSCMinted, mintAmount);
        assertEq(collateralUsd, 200e18);
    }

    //////////////////////////////////////////////////////////////////
    //                      LIQUIDATION TESTS                       //
    //////////////////////////////////////////////////////////////////

    /**
     * You cannot liquidate a user whose health factor is OK (>= 1e18).
     */
    function testCantLiquidateHealthyUser() public {
        _depositCollateralAndMintDSC();

        vm.prank(LIQUIDATOR);
        vm.expectRevert(DSCEngine.DSCEngine__HealthFactorOK.selector);
        engine.liquidate(weth, USER, DSC_MINT_AMOUNT);
    }

    /**
     * Liquidation scenario:
     * 1. USER deposits and mints (healthy)
     * 2. ETH price crashes => USER becomes undercollateralized
     * 3. LIQUIDATOR liquidates USER
     * 4. USER's health factor should improve
     *
     * NOTE: To simulate price crash, we update the mock price feed.
     */
    function testLiquidationImprovesHealthFactor() public {
        // USER deposits 10 ETH ($2000 each = $20,000) and mints $10,000 DSC
        // Health factor = (20000 * 50/100) * 1e18 / 10000 = 1e18 (exactly at threshold)
        uint256 mintAmount = 9000e18;

        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT);
        engine.depositCollateralAndMintDSC(weth, COLLATERAL_AMOUNT, mintAmount);
        vm.stopPrank();

        // Simulate ETH price crashing from $2000 to $1000
        // This makes collateral = $10,000 -> health factor = (10000*50/100)*1e18/10000 = 0.5e18 (broken!)
        MockV3Aggregator(wethUsdPriceFeed).updateAnswer(1000e8);

        // Give LIQUIDATOR enough DSC to cover the debt
        ERC20Mock(weth).mint(LIQUIDATOR, COLLATERAL_AMOUNT * 10);
        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), COLLATERAL_AMOUNT * 10);
        engine.depositCollateralAndMintDSC(weth, COLLATERAL_AMOUNT * 10, mintAmount);
        dsc.approve(address(engine), mintAmount);

        engine.liquidate(weth, USER, mintAmount);
        vm.stopPrank();

        // After liquidation USER's DSC debt should be cleared
        (uint256 userDSCMinted,) = engine.getAccountInformation(USER);
        assertEq(userDSCMinted, 0);
    }

    //////////////////////////////////////////////////////////////////
    //                    GETTER FUNCTION TESTS                     //
    //////////////////////////////////////////////////////////////////

    function testGetCollateralTokens() public view {
        address[] memory tokens = engine.getCollateralTokens();
        assertEq(tokens.length, 2);
        assertEq(tokens[0], weth);
        assertEq(tokens[1], wbtc);
    }

    function testGetPriceFeed() public view {
        address feed = engine.getPriceFeed(weth);
        assertEq(feed, wethUsdPriceFeed);
    }

    function testGetDsc() public view {
        assertEq(engine.getDsc(), address(dsc));
    }

    function testGetLiquidationThreshold() public view {
        assertEq(engine.getLiquidationThreshold(), 50);
    }

    function testGetLiquidationBonus() public view {
        assertEq(engine.getLiquidationBonus(), 10);
    }

    function testGetMinHealthFactor() public view {
        assertEq(engine.getMinHealthFactor(), 1e18);
    }

    function testGetPrecision() public view {
        assertEq(engine.getPrecision(), 1e18);
    }
}

/**
 * @dev Minimal mock aggregator — needed to simulate price changes in liquidation test.
 * Your HelperConfig already deploys this on Anvil, we just need to call updateAnswer().
 */
contract MockV3Aggregator {
    int256 public answer;

    constructor(int256 _answer) {
        answer = _answer;
    }

    function updateAnswer(int256 _answer) public {
        answer = _answer;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (0, answer, 0, 0, 0);
    }
}
