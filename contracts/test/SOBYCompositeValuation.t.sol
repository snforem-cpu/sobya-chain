// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SOBYCompositeValuation.sol";

contract MockCompositeMarket {
    uint256 public price = 2 ether;
    uint32 public elapsed = 30 minutes;
    bool public shouldRevert;

    function set(uint256 nextPrice, uint32 nextElapsed, bool fail) external {
        price = nextPrice;
        elapsed = nextElapsed;
        shouldRevert = fail;
    }

    function sobyInSUSD() external view returns (uint256, uint32) {
        require(!shouldRevert, "MOCK_MARKET_FAILURE");
        return (price, elapsed);
    }
}

contract SOBYCompositeValuationTest {
    MockCompositeMarket private market;
    SOBYCompositeValuation private valuation;

    function setUp() public {
        market = new MockCompositeMarket();
        valuation = new SOBYCompositeValuation(address(market));
    }

    function testUsesSOBYSUSDMarketRatioForCollateralAndLiquidation() public view {
        (uint256 collateralPrice, bool collateralValid) = valuation.collateralPriceSUSDWad();
        (uint256 liquidationPrice, bool liquidationValid) = valuation.liquidationPriceSUSDWad();
        require(collateralValid && liquidationValid, "EXPECTED_VALID");
        require(collateralPrice == 2 ether, "COLLATERAL_PRICE_WRONG");
        require(liquidationPrice == collateralPrice, "VALUATION_PATHS_DIVERGED");
    }

    function testRejectsInsufficientTWAPWindow() public {
        market.set(2 ether, 5 minutes, false);
        (uint256 price, bool valid) = valuation.collateralPriceSUSDWad();
        require(!valid && price == 0, "SHORT_TWAP_ACCEPTED");
    }

    function testRejectsExpiredTWAPWindow() public {
        market.set(2 ether, 3 hours, false);
        (uint256 price, bool valid) = valuation.collateralPriceSUSDWad();
        require(!valid && price == 0, "EXPIRED_TWAP_ACCEPTED");
    }

    function testMarketOracleRevertReturnsInvalid() public {
        market.set(2 ether, 30 minutes, true);
        (uint256 price, bool valid) = valuation.collateralPriceSUSDWad();
        require(!valid && price == 0, "MARKET_FAILURE_ACCEPTED");
    }

    function testZeroMarketPriceReturnsInvalid() public {
        market.set(0, 30 minutes, false);
        (uint256 price, bool valid) = valuation.collateralPriceSUSDWad();
        require(!valid && price == 0, "ZERO_PRICE_ACCEPTED");
    }
}
