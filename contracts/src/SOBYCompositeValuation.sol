// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISOBYCompositeMarket {
    function sobyInSUSD() external view returns (uint256 priceWad, uint32 elapsed);
}

/// @title SOBYA Relative Market Valuation
/// @notice Values WSOBY collateral in SOBY's SUSD-denominated unit of account using the SOBY/SUSD TWAP.
/// @dev SOBYA defines one SUSD as one dollar for internal debt/accounting denomination;
///      the pool discovers SOBY's changing value in SUSD. This relative quote does not
///      independently verify SUSD's external USD market price or create dollar redemption.
///      Thin, stale, manipulated, or unavailable TWAP observations fail closed.
contract SOBYCompositeValuation {
    uint32 public constant MIN_MARKET_TWAP = 30 minutes;
    uint32 public constant MAX_MARKET_TWAP = 2 hours;

    ISOBYCompositeMarket public immutable marketOracle;

    constructor(address marketOracle_) {
        require(marketOracle_ != address(0) && marketOracle_.code.length > 0, "SOBY_VALUE: BAD_MARKET");
        marketOracle = ISOBYCompositeMarket(marketOracle_);
    }

    /// @notice Returns the market value of one WSOBY in SUSD, scaled to 1e18.
    /// @dev Used for collateralization and liquidation in the same denomination as debt.
    function collateralPriceSUSDWad() external view returns (uint256 priceWad, bool valid) {
        return _marketPrice();
    }

    /// @notice Returns the same validated SOBY/SUSD TWAP for liquidation settlement.
    function liquidationPriceSUSDWad() external view returns (uint256 priceWad, bool valid) {
        return _marketPrice();
    }

    function _marketPrice() private view returns (uint256 priceWad, bool valid) {
        uint32 elapsed;
        try marketOracle.sobyInSUSD() returns (uint256 marketPrice, uint32 marketElapsed) {
            priceWad = marketPrice;
            elapsed = marketElapsed;
        } catch {
            return (0, false);
        }
        valid = priceWad > 0 && elapsed >= MIN_MARKET_TWAP && elapsed <= MAX_MARKET_TWAP;
        if (!valid) return (0, false);
    }
}
