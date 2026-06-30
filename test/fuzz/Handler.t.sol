//SPDX-License-Identifier: MIT

pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";

contract Handler is Test {
    DSCEngine dsce;
    DecentralizedStableCoin dsc;

    ERC20Mock weth;
    ERC20Mock wbtc;

    uint256 public TimeMintisCalled = 0;
    uint256 MAX_DEPOSIT_SIZE = type(uint96).max;
    MockV3Aggregator public ethUsdpricefeed;
    MockV3Aggregator public btcUsdpricefeed;
    address[] public usersWithCollateralDeposited; // ← HERE, at contract level

    constructor(DSCEngine _dscEngine, DecentralizedStableCoin _dsc) {
        dsce = _dscEngine;
        dsc = _dsc;
        address[] memory collateraltokens = dsce.getCollateralTokens();
        weth = ERC20Mock(collateraltokens[0]);
        wbtc = ERC20Mock(collateraltokens[1]);

        ethUsdpricefeed = MockV3Aggregator(dsce.getPriceFeed(address(weth)));
        btcUsdpricefeed = MockV3Aggregator(dsce.getPriceFeed(address(wbtc)));

    }

   function updateCollateralPrice(uint96 newPrice) public {
    // price can't drop below $1 (with 8 decimals = 1e8)
    int256 newPriceInt = int256(uint256(bound(newPrice, 1e8, type(uint96).max)));
    ethUsdpricefeed.updateAnswer(newPriceInt);
    }

    function mintDSC(uint256 amount, uint256 addressSeed) public { // ← addressSeed added
        if (usersWithCollateralDeposited.length == 0) return; // if no users have deposited collateral, we can't mint, so we return early

        address sender = usersWithCollateralDeposited[addressSeed % usersWithCollateralDeposited.length]; //

        (uint256 totalDSCMinted, uint256 collateralValue) = dsce.getAccountInformation(sender);
        int256 maxDSCToMint = (int256(collateralValue) / 2) - int256(totalDSCMinted);
        if (maxDSCToMint <= 0) return;

        amount = bound(amount, 1, uint256(maxDSCToMint));

        vm.startPrank(sender);
        dsce.mintDSC(amount);
        TimeMintisCalled++;
        vm.stopPrank();
    }

    function depositCollateral(uint256 collateralseed, uint256 amount) public {
        ERC20Mock collateralToken = _getCollateralFromSeed(collateralseed);
        amount = bound(amount, 1, MAX_DEPOSIT_SIZE);

        vm.startPrank(msg.sender);
        collateralToken.mint(msg.sender, amount);
        collateralToken.approve(address(dsce), amount);
        dsce.depositCollateral(address(collateralToken), amount);
        vm.stopPrank();

        usersWithCollateralDeposited.push(msg.sender);
    }

    function redeemCollateral(uint256 collateralseed, uint256 amount) public {
        ERC20Mock collateralToken = _getCollateralFromSeed(collateralseed);
        uint256 maxCollateralToredeem = dsce.getCollateralBalanceOfUser(address(collateralToken), msg.sender);
        amount = bound(amount, 0, maxCollateralToredeem);
        if (amount == 0) return;

        vm.startPrank(msg.sender);
        dsce.redeemCollateral(address(collateralToken), amount);
        vm.stopPrank();
    }

    function _getCollateralFromSeed(uint256 collateralseed) private view returns (ERC20Mock) {
        if (collateralseed % 2 == 0) return weth;
        return wbtc;
    }
}