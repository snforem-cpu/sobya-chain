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

contract MockSUSDUSDReference {
    uint256 public price = 1 ether;
    uint256 public updatedAt;
    bool public shouldRevert;

    constructor() { updatedAt = block.timestamp; }

    function set(uint256 nextPrice, uint256 timestamp, bool fail) external {
        price = nextPrice;
        updatedAt = timestamp;
        shouldRevert = fail;
    }

    function susdUsdPriceWad() external view returns (uint256, uint256) {
        require(!shouldRevert, "MOCK_REFERENCE_FAILURE");
        return (price, updatedAt);
    }
}

interface VmCompositeValuation {
    function warp(uint256 timestamp) external;
}

contract SOBYCompositeValuationTest {
    VmCompositeValuation private constant vm =
        VmCompositeValuation(address(uint160(uint256(keccak256("hevm cheat code")))));

    MockCompositeMarket private market;
    MockSUSDUSDReference private usdReference;
    SOBYCompositeValuation private valuation;

    function setUp() public {
        market = new MockCompositeMarket();
        usdReference = new MockSUSDUSDReference();
        valuation = new SOBYCompositeValuation(address(market), address(usdReference), 1 hours, 200);
    }

    function testCombinesMarketRatioWithIndependentSUSDUSDReference() public {
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(valid, "EXPECTED_VALID");
        require(price == 2 ether, "COMPOSITE_PRICE_WRONG");
    }

    function testRejectsSUSDDepegOutsideConfiguredBand() public {
        usdReference.set(0.95 ether, block.timestamp, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "DEPEG_ACCEPTED");
    }

    function testRejectsMissingOrFutureReferenceTimestamp() public {
        usdReference.set(1 ether, 0, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "MISSING_TIMESTAMP_ACCEPTED");
    }

    function testRejectsInsufficientTWAPWindow() public {
        market.set(2 ether, 5 minutes, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "SHORT_TWAP_ACCEPTED");
    }

    function testReferenceRevertReturnsInvalid() public {
        usdReference.set(1 ether, block.timestamp, true);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "REFERENCE_FAILURE_ACCEPTED");
    }

    function testExposesValidatedSUSDUnitPriceForDebtAccounting() public view {
        (uint256 price, bool valid) = valuation.susdUsdPriceWad();
        require(valid && price == 1 ether, "SUSD_UNIT_PRICE_INVALID");
    }

    function testRejectsStaleSUSDUnitPriceForDebtAccounting() public {
        vm.warp(10_000);
        usdReference.set(1 ether, 1, false);
        (uint256 price, bool valid) = valuation.susdUsdPriceWad();
        require(!valid && price == 0, "STALE_SUSD_UNIT_PRICE_ACCEPTED");
    }

    function testRejectsFutureSUSDUnitPriceForDebtAccounting() public {
        usdReference.set(1 ether, block.timestamp + 1, false);
        (uint256 price, bool valid) = valuation.susdUsdPriceWad();
        require(!valid && price == 0, "FUTURE_SUSD_UNIT_PRICE_ACCEPTED");
    }

    function testSoftTargetDownsideBandStopsBorrowValuationBelow99Cents() public {
        usdReference.set(0.989 ether, block.timestamp, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "ISSUANCE_NOT_STOPPED_BELOW_099");
    }

    function testSoftTargetAllowsCollateralizedIssuanceAbove101WithinConfiguredCeiling() public {
        usdReference.set(1.015 ether, block.timestamp, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(valid, "CONTROLLED_ABOVE_TARGET_ISSUANCE_BLOCKED");
        require(price == 2.03 ether, "ABOVE_TARGET_COMPOSITE_PRICE_WRONG");
    }

    function testSoftTargetStopsIssuanceAboveConfiguredUpperDeviation() public {
        usdReference.set(1.021 ether, block.timestamp, false);
        (uint256 price, bool valid) = valuation.collateralUsdPriceWad();
        require(!valid && price == 0, "UPPER_DEVIATION_CEILING_IGNORED");
    }

}
