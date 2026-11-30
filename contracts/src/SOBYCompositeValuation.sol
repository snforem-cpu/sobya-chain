// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISOBYCompositeMarket {
    function sobyInSUSD() external view returns (uint256 priceWad, uint32 elapsed);
}

interface ISUSDUSDReference {
    /// @notice USD value of one SUSD, scaled to 1e18, and its last update timestamp.
    /// @dev This source MUST be independent of the SOBY/SUSD pool.
    function susdUsdPriceWad() external view returns (uint256 priceWad, uint256 updatedAt);
}

/// @title SOBYA Composite Collateral Valuation
/// @notice Converts the SOBY/SUSD TWAP into a USD collateral value using an independent SUSD/USD reference.
/// @dev This contract does not create a USD peg. It only composes two inputs and fails closed when
///      the independent SUSD/USD reference is stale or SUSD deviates too far from the $1 target.
contract SOBYCompositeValuation {
    uint256 public constant WAD = 1e18;
    uint256 public constant BPS = 10_000;
    uint32 public constant MIN_MARKET_TWAP = 30 minutes;
    uint32 public constant MAX_MARKET_TWAP = 2 hours;

    ISOBYCompositeMarket public immutable marketOracle;
    ISUSDUSDReference public immutable susdUsdReference;
    uint256 public immutable maxReferenceAge;
    uint256 public immutable maxSusdDeviationBps;

    constructor(
        address marketOracle_,
        address susdUsdReference_,
        uint256 maxReferenceAge_,
        uint256 maxSusdDeviationBps_
    ) {
        require(marketOracle_ != address(0) && marketOracle_.code.length > 0, "SOBY_VALUE: BAD_MARKET");
        require(susdUsdReference_ != address(0) && susdUsdReference_.code.length > 0, "SOBY_VALUE: BAD_REFERENCE");
        require(maxReferenceAge_ >= 60 && maxReferenceAge_ <= 1 days, "SOBY_VALUE: BAD_MAX_AGE");
        require(maxSusdDeviationBps_ > 0 && maxSusdDeviationBps_ <= 500, "SOBY_VALUE: BAD_DEVIATION");
        marketOracle = ISOBYCompositeMarket(marketOracle_);
        susdUsdReference = ISUSDUSDReference(susdUsdReference_);
        maxReferenceAge = maxReferenceAge_;
        maxSusdDeviationBps = maxSusdDeviationBps_;
    }

    /// @notice Returns the SOBY/SUSD TWAP in SUSD per WSOBY, scaled to 1e18.
    /// @dev This path is for liquidation settlement only; it makes no claim about SUSD/USD.
    function liquidationPriceSUSDWad() external view returns (uint256 priceWad, bool valid) {
        uint32 elapsed;
        try marketOracle.sobyInSUSD() returns (uint256 marketPrice, uint32 marketElapsed) {
            priceWad = marketPrice;
            elapsed = marketElapsed;
        } catch {
            return (0, false);
        }
        valid = priceWad > 0 && elapsed >= MIN_MARKET_TWAP && elapsed <= MAX_MARKET_TWAP;
    }

    /// @notice Returns USD value of one whole WSOBY, scaled to 1e18, and validity.
    /// @dev Borrow/withdraw valuation remains fail-closed on the independent SUSD/USD reference.
    /// @notice USD value of one SUSD, scaled to 1e18, after freshness and deviation checks.
    /// @dev Vault debt is denominated in SUSD, so its USD value must use this live unit price.
    function susdUsdPriceWad() external view returns (uint256 priceWad, bool valid) {
        uint256 updatedAt;
        try susdUsdReference.susdUsdPriceWad() returns (uint256 referencePrice, uint256 timestamp) {
            priceWad = referencePrice;
            updatedAt = timestamp;
        } catch {
            return (0, false);
        }
        if (priceWad == 0 || updatedAt == 0 || updatedAt > block.timestamp) return (0, false);
        if (block.timestamp - updatedAt > maxReferenceAge) return (0, false);

        uint256 lowerBound = WAD * (BPS - 100) / BPS;
        uint256 upperBound = WAD * (BPS + maxSusdDeviationBps) / BPS;
        if (priceWad < lowerBound || priceWad > upperBound) return (0, false);
        return (priceWad, true);
    }

    function collateralUsdPriceWad() external view returns (uint256 priceWad, bool valid) {
        uint256 sobyInSusd;
        uint32 elapsed;
        try marketOracle.sobyInSUSD() returns (uint256 marketPrice, uint32 marketElapsed) {
            sobyInSusd = marketPrice;
            elapsed = marketElapsed;
        } catch {
            return (0, false);
        }

        if (sobyInSusd == 0 || elapsed < MIN_MARKET_TWAP || elapsed > MAX_MARKET_TWAP) {
            return (0, false);
        }

        uint256 susdUsd;
        uint256 updatedAt;
        try susdUsdReference.susdUsdPriceWad() returns (uint256 referencePrice, uint256 timestamp) {
            susdUsd = referencePrice;
            updatedAt = timestamp;
        } catch {
            return (0, false);
        }

        if (susdUsd == 0 || updatedAt == 0 || updatedAt > block.timestamp) return (0, false);
        if (block.timestamp - updatedAt > maxReferenceAge) return (0, false);

        // Stability response is intentionally asymmetric:
        // - below $0.99: stop new borrowing/debt-backed withdrawals;
        // - above $1.01: collateralized issuance may continue, but only up to
        //   the separately configured upper deviation ceiling (max 5%).
        // This is an issuance circuit breaker, not a market peg or redemption promise.
        uint256 lowerBound = WAD * (BPS - 100) / BPS;
        uint256 upperBound = WAD * (BPS + maxSusdDeviationBps) / BPS;
        if (susdUsd < lowerBound || susdUsd > upperBound) return (0, false);

        if (sobyInSusd > type(uint256).max / susdUsd) return (0, false);
        priceWad = sobyInSusd * susdUsd / WAD;
        valid = priceWad > 0;
    }
}
