// SPDX-License-Identifier: MIT

// This is considered an Exogenous, Decentralized, Anchored (pegged), Crypto Collateralized low volitility coin

// Layout of Contract:
// version
// imports
// interfaces, libraries, contracts
// errors
// Type declarations
// State variables
// Events
// Modifiers
// Functions

// Layout of Functions:
// constructor
// receive function (if exists)
// fallback function (if exists)
// external
// public
// internal
// private
// view & pure functions

pragma solidity ^0.8.19;

import {DecentralizedStableCoin} from "./DecentralizedStableCoin.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import {OracleLib} from "./libraries/OracleLib.sol"; 

/**
 * @title : DSCEngine
 * @author : 0xSmith
 * the system is designed to be as minimal as possible, and have the token maintain a 1:1 peg with the USD
 * this stabelcoin has propeties:
 * - exogenous collateral (ETH & BTC)
 * - Dollar pegged
 * - algorithmic minting and burning(stabbility)
 *
 * it is similar to DAI, if DAI had no governance, no fees, and was only backed by wETH and wBTC.
 *
 *
 * our DSC system shoud always be "overcollateralized".
 * at no point should the value of all the collateral be <= the $ backed value of all the DSC.
 * @notice : this contract is the engine(core) of the DSC system.it handle all logic for minting and
 * redeming DSC, as well as depositing and withdrawing collateral.
 * @notice : this contract is VERY loosy based on DSC (DAI) system.
 *
 */
contract DSCEngine is ReentrancyGuard {
    /////////////////////errors/////////////////////
    error DSCEngine__NeedsMoreThanZero();
    error DSCEngine__TokenAndPriceFeedLengthMismatch();
    error DSCEngine__NotAllowedToken();
    error DSCEngine__TransferFailed();
    error DSCEngine__HealthFactorBroken(uint256 healthFactor);
    error DSCEngine__MintFailed();
    error DSCEngine__HealthFactorOK();
    error DSCEngine__HealthFactorNotImproved();

    /////////////////////errors/////////////////////
    using OracleLib for AggregatorV3Interface; 

    /////////////////////state variables/////////////////////
    uint256 private constant ADDITIONAL_FEED_PRECISION = 1e10;
    uint256 private constant PRECISION = 1e18;
    uint256 private constant LIQUIDATION_THRESHOLD = 50; // 50% collateralization ratio
    uint256 private constant LIQUIDATION_PRECISION = 100;
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;
    uint256 private constant LIQUIDATION_BONUS = 10; //this means a 10% bonus

    mapping(address token => address priceFeed) private s_priceFeeds;
    mapping(address user => mapping(address token => uint256 amount)) private s_collateralDeposited;
    mapping(address user => uint256 amountDSCMinted) private s_DSCMinted;
    address[] private s_collateralTokens;

    DecentralizedStableCoin private immutable i_dsc;

    /////////////////////events/////////////////////
    event CollateralDeposited(address indexed user, address indexed token, uint256 amount);
    event RedeemedCollateral(
        address indexed redeemedFrom, address indexed redeemedTo, address indexed token, uint256 amount
    );

    /////////////////////modifiers/////////////////////
    modifier Morethanzero(uint256 amount) {
        _Morethanzero(amount); // call the internal function
        _;
    }

    function _Morethanzero(uint256 amount) internal pure {
        if (amount <= 0) {
            revert DSCEngine__NeedsMoreThanZero();
        }
    }

    modifier IsAllowedToken(address token) {
        _IsAllowedToken(token);
        _;
    }

    function _IsAllowedToken(address token) internal view {
        if (s_priceFeeds[token] == address(0)) {
            revert DSCEngine__NotAllowedToken();
        }
    }
    /////////////functions/////////////////////

    constructor(address[] memory tokenaddresses, address[] memory priceFeedAddresses, address dscaddress) {
        // we want to set the price feed for each token, and also set the dsc address
        // we also want to make sure that the length of the token addresses and price feed addresses are same.
        if (tokenaddresses.length != priceFeedAddresses.length) {
            revert DSCEngine__TokenAndPriceFeedLengthMismatch();
        }
        for (uint256 i = 0; i < tokenaddresses.length; i++) {
            s_priceFeeds[tokenaddresses[i]] = priceFeedAddresses[i];
            s_collateralTokens.push(tokenaddresses[i]);
        }
        i_dsc = DecentralizedStableCoin(dscaddress);
    }

    /////////external functions///////////////

    /**
     *
     * @param collateralAddress : the address of the deposited collateral token
     * @param amountcollateral : amount of the collateral token to deposit
     * @param amountDSCToMint : amount of stabel coin to be minted
     * @notice this function will deposit your token as collateral and mint the appropriate amount of DSC in one transaction.
     */
    function depositCollateralAndMintDSC(address collateralAddress, uint256 amountcollateral, uint256 amountDSCToMint)
        external
    {
        depositCollateral(collateralAddress, amountcollateral);
        mintDSC(amountDSCToMint);
    }
    /**
     *@notice : follow CEI pattern (check, effects, interactions).
     * @param collateralAddress : the address of the token to deposit as collateral
     * @param amountcollateral : the amount of the token to deposit as collateral
     */

    function depositCollateral(address collateralAddress, uint256 amountcollateral)
        public
        Morethanzero(amountcollateral)
        IsAllowedToken(collateralAddress)
        nonReentrant
    {
        s_collateralDeposited[msg.sender][collateralAddress] += amountcollateral;
        emit CollateralDeposited(msg.sender, collateralAddress, amountcollateral);
        bool success = IERC20(collateralAddress).transferFrom(msg.sender, address(this), amountcollateral);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    //in order to redeem collateral,
    //1. the health factor of the user must be above 1 after the collateral pulled
    function redeemCollateralForDSC(address tokencollateralAddress, uint256 amountCollateral, uint256 amountDSCToBurn)
        external
    {
        burnDSC(amountDSCToBurn);
        redeemCollateral(tokencollateralAddress, amountCollateral);
    }

    function redeemCollateral(address tokenAddressCollateral, uint256 amountCollateral)
        public
        Morethanzero(amountCollateral)
        nonReentrant
    {
        _redeemcollateral(tokenAddressCollateral, amountCollateral, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    /**
     * @notice : follow CEI pattern
     * @param amountDSCToMint : amount of DSC to mint,
     * the user must have enough collateral deposited to mint the amount of DSC they want.
     */
    function mintDSC(uint256 amountDSCToMint) public Morethanzero(amountDSCToMint) nonReentrant {
        s_DSCMinted[msg.sender] += amountDSCToMint;
        //if they mint too much (150DSC, $100 ETH)
        _revertIfHealthFactorIsBroken(msg.sender);
        bool minted = i_dsc.mint(msg.sender, amountDSCToMint);
        if (!minted) {
            revert DSCEngine__MintFailed();
        }
    }

    function burnDSC(uint256 amount) public Morethanzero(amount) {
        _burnDSC(amount, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender); //i don't think this line would ever hit.
    }

    //if we do start nearing undercollateralization, we need someone to liquidate the positions.

    //$100 ETH backing $50 DSC <- DSC isn't worth $1!!!

    //$75 backing $50 DSC.
    // liquidator take $75 backing and burns off the DSC ($50).

    // if someone is almost undercollateralized, we will pay to liquidate them.

    /**
     *
     * @param collateral :the erc20 collateral address to liquidate from the user
     * @param user : the user that broke healthfactor, their health factor should be below MIN_HEALTH_FACTOR
     * @param debtTocover : the amount of DSC you want to burn to improve health factor
     * @notice : you can partially liquidate for user
     * @notice : you will get a liquidation bonus for taking the user's postions
     * @notice : this function working assume the protocol will be roughly 200% overcollateralized
     * in order for this to work
     * @notice : a Known bug would be if the protocol were 100% or less collaterized, then would'nt be able to
     * incentive the liquidator.
     * for example, if the price of the collateral plummented before anyone could be liquidated
     * follow CEI : check, Effects, and Intercation
     */

    function liquidate(address collateral, address user, uint256 debtTocover)
        external
        Morethanzero(debtTocover)
        nonReentrant
    {
        //need to check the health factor of the user
        uint256 startinghealthfactor = _HealthFactor(user);
        if (startinghealthfactor >= MIN_HEALTH_FACTOR) {
            revert DSCEngine__HealthFactorOK();
        }
        // we want to burn their DSC "debt"
        // and take their collateral
        uint256 tokenAmountfromDebtCovered = gettokenAmountFromUsd(collateral, debtTocover);
        uint256 collateralBonus = (tokenAmountfromDebtCovered * LIQUIDATION_BONUS) / LIQUIDATION_PRECISION;

        uint256 totalCollateralToRedeem = (tokenAmountfromDebtCovered + collateralBonus);
        // fix - correct order
        _redeemcollateral(collateral, totalCollateralToRedeem, user, msg.sender);
        //we need to burn DSC.
        _burnDSC(debtTocover, user, msg.sender);

        uint256 endinghealthfactor = _HealthFactor(user);
        if (endinghealthfactor <= startinghealthfactor) {
            revert DSCEngine__HealthFactorNotImproved();
        }
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function getAccountInformation(address user)
        external
        view
        returns (uint256 totalDSCMinted, uint256 totalCollateralValueInUSD)
    {
        (totalDSCMinted, totalCollateralValueInUSD) = _getAccountInformation(user);
    }

    function getHealthFactor() external view returns (uint256) {
        return _HealthFactor(msg.sender);
    }

    /////////////////////private & internal view functions/////////////////////
    function _burnDSC(uint256 amountDSCToBurn, address onBehalfOf, address dscfrom) private {
        s_DSCMinted[onBehalfOf] -= amountDSCToBurn;
        (bool success) = i_dsc.transferFrom(dscfrom, address(this), amountDSCToBurn);
        if (!success) {
            revert DSCEngine__TransferFailed();
        } else {
            i_dsc.burn(amountDSCToBurn);
        }
    }

    function _redeemcollateral(address tokenCollateralAddress, uint256 amountCollateral, address from, address to)
        private
    {
        s_collateralDeposited[from][tokenCollateralAddress] -= amountCollateral;
        emit RedeemedCollateral(from, to, tokenCollateralAddress, amountCollateral);
        bool success = IERC20(tokenCollateralAddress).transfer(to, amountCollateral);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    function _getAccountInformation(address user)
        private
        view
        returns (uint256 totalDSCMinted, uint256 totalCollateralValueInUSD)
    {
        totalDSCMinted = s_DSCMinted[user];
        totalCollateralValueInUSD = getAccountCollateralValue(user);
    }

    /**
     * returns how close a user is to being liquidated
     * if a user goes below 1, then they are liguidated.
     *
     */
    function _HealthFactor(address user) private view returns (uint256) {
        //total DSC minted,.
        //total collateral value in USD
        (uint256 totalDSCMinted, uint256 totalCollateralValueInUSD) = _getAccountInformation(user);

        if (totalDSCMinted == 0) return type(uint256).max;

        uint256 totalValueAdjustedForThreshold =
            (totalCollateralValueInUSD * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;

        return (totalValueAdjustedForThreshold * PRECISION) / totalDSCMinted;
    }

    function _revertIfHealthFactorIsBroken(address user) internal view {
        uint256 userhealthfactor = _HealthFactor(user);
        if (userhealthfactor < MIN_HEALTH_FACTOR) {
            revert DSCEngine__HealthFactorBroken(userhealthfactor);
        }
    }

    /////////////////////public & external view functions/////////////////////
    function gettokenAmountFromUsd(address token, uint256 weiamountInUsd) public view returns (uint256) {
        //price of token.
        // $/ETH ETH.
        //  2000/ETH, $1000 = 0.5 ETH
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeeds[token]);
        (, int256 price,,,) = priceFeed.staleChecklatestRoundData();
        return (weiamountInUsd * PRECISION) / (uint256(price) * ADDITIONAL_FEED_PRECISION);
    }

    function getAccountCollateralValue(address user) public view returns (uint256) {
        uint256 totalCollateralValueInUSD = 0;
        //loop through each collateral token, get the amount they've deposited
        //and map it to the price
        for (uint256 i = 0; i < s_collateralTokens.length; i++) {
            address token = s_collateralTokens[i];
            uint256 amount = s_collateralDeposited[user][token]; //
            totalCollateralValueInUSD += getUsdValue(token, amount);
        }

        return totalCollateralValueInUSD;
    }

    function getUsdValue(address token, uint256 amount) public view returns (uint256) {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeeds[token]);
        (, int256 price,,,) = priceFeed.latestRoundData();
        //
        return uint256(uint256(price) * ADDITIONAL_FEED_PRECISION * amount) / PRECISION; // (1000 * 1e8 = (1e10))
    }

    function getCollateralTokens() external view returns (address[] memory) {
        return s_collateralTokens;
    }

    function getCollateralBalanceOfUser(address user, address token) external view returns (uint256) {
        return s_collateralDeposited[user][token];
    }

    function getPriceFeed(address token) external view returns (address) {
        return s_priceFeeds[token];
    }

    function getDsc() external view returns (address) {
        return address(i_dsc);
    }

    function getLiquidationThreshold() external pure returns (uint256) {
        return LIQUIDATION_THRESHOLD;
    }

    function getLiquidationBonus() external pure returns (uint256) {
        return LIQUIDATION_BONUS;
    }

    function getMinHealthFactor() external pure returns (uint256) {
        return MIN_HEALTH_FACTOR;
    }
    function getPrecision() external pure returns (uint256) {
        return PRECISION;
    }
}
