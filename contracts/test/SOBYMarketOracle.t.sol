// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SOBYMarketOracle.sol";

contract MockMarketToken {
    uint8 public immutable decimals;

    constructor(uint8 decimals_) {
        decimals = decimals_;
    }
}

contract MockMarketPair {
    address public immutable token0;
    address public immutable token1;
    uint112 public reserve0;
    uint112 public reserve1;

    constructor(address token0_, address token1_) {
        token0 = token0_;
        token1 = token1_;
    }

    function setReserves(uint112 reserve0_, uint112 reserve1_) external {
        reserve0 = reserve0_;
        reserve1 = reserve1_;
    }

    function getReserves() external view returns (uint112, uint112, uint32) {
        return (reserve0, reserve1, 0);
    }
}

contract MockMarketTwap {
    uint256 public amountOut;
    uint32 public elapsed;

    function set(uint256 amountOut_, uint32 elapsed_) external {
        amountOut = amountOut_;
        elapsed = elapsed_;
    }

    function consult(address, address, uint256) external view returns (uint256, uint32) {
        return (amountOut, elapsed);
    }
}

contract SOBYMarketOracleTest {
    MockMarketToken private soby;
    MockMarketToken private susd;
    MockMarketPair private pair;
    MockMarketTwap private twap;
    SOBYMarketOracle private oracle;

    function setUp() public {
        soby = new MockMarketToken(18);
        susd = new MockMarketToken(6);
        pair = new MockMarketPair(address(soby), address(susd));
        pair.setReserves(100 ether, 1_000_000_000);
        twap = new MockMarketTwap();
        twap.set(1_500_000, 1 hours);
        oracle = new SOBYMarketOracle(
            address(pair),
            address(twap),
            address(soby),
            address(susd),
            10 ether,
            100_000_000
        );
    }

    function testNormalizesSixDecimalSUSDToWad() public view {
        (uint256 priceWad, uint32 elapsed) = oracle.sobyInSUSD();
        require(priceWad == 1.5 ether, "PRICE_NORMALIZATION");
        require(elapsed == 1 hours, "TWAP_WINDOW");
    }

    function testSupportsReversePairTokenOrder() public {
        MockMarketPair reversePair = new MockMarketPair(address(susd), address(soby));
        reversePair.setReserves(1_000_000_000, 100 ether);
        MockMarketTwap reverseTwap = new MockMarketTwap();
        reverseTwap.set(2_250_000, 45 minutes);
        SOBYMarketOracle reverseOracle = new SOBYMarketOracle(
            address(reversePair),
            address(reverseTwap),
            address(soby),
            address(susd),
            10 ether,
            100_000_000
        );

        (uint256 priceWad, uint32 elapsed) = reverseOracle.sobyInSUSD();
        require(priceWad == 2.25 ether, "REVERSE_PRICE");
        require(elapsed == 45 minutes, "REVERSE_WINDOW");
    }

    function testRejectsThinSobyReserve() public {
        pair.setReserves(9 ether, 1_000_000_000);
        (bool ok,) = address(oracle).staticcall(abi.encodeWithSelector(oracle.sobyInSUSD.selector));
        require(!ok, "THIN_SOBY_ACCEPTED");
    }

    function testRejectsThinSUSDReserve() public {
        pair.setReserves(100 ether, 99_999_999);
        (bool ok,) = address(oracle).staticcall(abi.encodeWithSelector(oracle.sobyInSUSD.selector));
        require(!ok, "THIN_SUSD_ACCEPTED");
    }

    function testRejectsZeroTwapQuote() public {
        twap.set(0, 1 hours);
        (bool ok,) = address(oracle).staticcall(abi.encodeWithSelector(oracle.sobyInSUSD.selector));
        require(!ok, "ZERO_QUOTE_ACCEPTED");
    }

    function testRejectsRoundedZeroPrice() public {
        MockMarketToken sixDecimalSoby = new MockMarketToken(6);
        MockMarketPair tinyPair = new MockMarketPair(address(sixDecimalSoby), address(susd));
        tinyPair.setReserves(1_000_000, 1_000_000);
        MockMarketTwap tinyTwap = new MockMarketTwap();
        tinyTwap.set(1, 1 hours);
        SOBYMarketOracle tinyOracle = new SOBYMarketOracle(
            address(tinyPair),
            address(tinyTwap),
            address(sixDecimalSoby),
            address(susd),
            1,
            1
        );
        (bool ok,) = address(tinyOracle).staticcall(abi.encodeWithSelector(tinyOracle.sobyInSUSD.selector));
        require(!ok, "ROUNDED_ZERO_ACCEPTED");
    }

    function testRejectsPairWithDifferentTokens() public {
        MockMarketToken other = new MockMarketToken(18);
        MockMarketPair wrongPair = new MockMarketPair(address(soby), address(other));
        wrongPair.setReserves(100 ether, 100 ether);
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.deployOracle.selector,
                address(wrongPair),
                address(twap),
                address(soby),
                address(susd)
            )
        );
        require(!ok, "WRONG_PAIR_ACCEPTED");
    }

    function deployOracle(address pair_, address twap_, address soby_, address susd_) external {
        new SOBYMarketOracle(pair_, twap_, soby_, susd_, 1, 1);
    }

    function testRejectsUnsupportedTokenDecimals() public {
        MockMarketToken unsupported = new MockMarketToken(19);
        MockMarketPair unsupportedPair = new MockMarketPair(address(soby), address(unsupported));
        unsupportedPair.setReserves(100 ether, 100 ether);
        (bool ok,) = address(this).call(
            abi.encodeWithSelector(
                this.deployOracle.selector,
                address(unsupportedPair),
                address(twap),
                address(soby),
                address(unsupported)
            )
        );
        require(!ok, "UNSUPPORTED_DECIMALS_ACCEPTED");
    }
}
