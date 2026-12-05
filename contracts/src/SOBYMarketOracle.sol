// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ISOBYMarketPair {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function getReserves() external view returns (uint112, uint112, uint32);
}

interface ISOBYMarketToken {
    function decimals() external view returns (uint8);
}

interface ISOBYMarketTwap {
    function consult(address pair, address tokenIn, uint256 amountIn)
        external view returns (uint256 amountOut, uint32 elapsed);
}

/// @title SOBY/SUSD Market Oracle
/// @notice Reports the time-weighted market ratio in SUSD per SOBY.
/// @dev SUSD has a published 1:1 USD reference supported by the SafeHaven cash reserve.
///      This oracle reports the live SOBY/SUSD exchange rate for the canonical pair; it reads
///      the DEX market and does not read the reserve certificate or custody balance. The configured pair must be the
///      trusted SOBYA factory used by the supplied TWAP oracle.
contract SOBYMarketOracle {
    uint256 public constant WAD = 1e18;

    ISOBYMarketPair public immutable pair;
    ISOBYMarketTwap public immutable twapOracle;
    address public immutable soby;
    address public immutable susd;
    uint8 public immutable sobyDecimals;
    uint8 public immutable susdDecimals;
    uint256 public immutable minSobyReserve;
    uint256 public immutable minSusdReserve;

    constructor(
        address pair_,
        address twapOracle_,
        address soby_,
        address susd_,
        uint256 minSobyReserve_,
        uint256 minSusdReserve_
    ) {
        require(pair_ != address(0) && pair_.code.length > 0, "SOBY_MARKET: INVALID_PAIR");
        require(twapOracle_ != address(0) && twapOracle_.code.length > 0, "SOBY_MARKET: INVALID_TWAP");
        require(soby_ != address(0) && susd_ != address(0) && soby_ != susd_, "SOBY_MARKET: INVALID_TOKENS");
        require(minSobyReserve_ > 0 && minSusdReserve_ > 0, "SOBY_MARKET: INVALID_DEPTH");
        address t0 = ISOBYMarketPair(pair_).token0();
        address t1 = ISOBYMarketPair(pair_).token1();
        require(
            (t0 == soby_ && t1 == susd_) || (t0 == susd_ && t1 == soby_),
            "SOBY_MARKET: PAIR_MISMATCH"
        );
        uint8 sd = ISOBYMarketToken(soby_).decimals();
        uint8 ud = ISOBYMarketToken(susd_).decimals();
        require(sd <= 18 && ud <= 18, "SOBY_MARKET: UNSUPPORTED_DECIMALS");

        pair = ISOBYMarketPair(pair_);
        twapOracle = ISOBYMarketTwap(twapOracle_);
        soby = soby_;
        susd = susd_;
        sobyDecimals = sd;
        susdDecimals = ud;
        minSobyReserve = minSobyReserve_;
        minSusdReserve = minSusdReserve_;
    }

    /// @notice Returns SUSD per SOBY, scaled to 18 decimals, and the observed TWAP duration.
    function sobyInSUSD() external view returns (uint256 priceWad, uint32 elapsed) {
        (uint112 r0, uint112 r1,) = pair.getReserves();
        uint256 sobyReserve = pair.token0() == soby ? uint256(r0) : uint256(r1);
        uint256 susdReserve = pair.token0() == susd ? uint256(r0) : uint256(r1);
        require(sobyReserve >= minSobyReserve, "SOBY_MARKET: THIN_SOBY_SIDE");
        require(susdReserve >= minSusdReserve, "SOBY_MARKET: THIN_SUSD_SIDE");

        uint256 oneSoby = 10 ** uint256(sobyDecimals);
        uint256 susdOut;
        (susdOut, elapsed) = twapOracle.consult(address(pair), soby, oneSoby);
        require(susdOut > 0, "SOBY_MARKET: ZERO_PRICE");

        // Convert raw SUSD units to an 18-decimal SUSD-per-SOBY ratio.
        if (susdDecimals < 18) {
            priceWad = susdOut * (10 ** uint256(18 - susdDecimals));
        } else if (susdDecimals > 18) {
            priceWad = susdOut / (10 ** uint256(susdDecimals - 18));
        } else {
            priceWad = susdOut;
        }
        require(priceWad > 0, "SOBY_MARKET: ROUNDED_ZERO");
    }
}
