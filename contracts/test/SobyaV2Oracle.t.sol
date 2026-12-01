// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/SobyaV2Factory.sol";
import "../src/SobyaV2Pair.sol";
import "../src/SobyaV2Oracle.sol";
import "../src/SOBYMarketOracle.sol";

interface VmOracle {
    function warp(uint256) external;
}

contract OracleMockToken {
    mapping(address => uint256) public balanceOf;
    function decimals() external pure returns (uint8) { return 18; }
    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }
    function burn(address from, uint256 amount) external {
        require(balanceOf[from] >= amount, "MOCK: BALANCE");
        balanceOf[from] -= amount;
    }
    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "MOCK: BALANCE");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract SobyaV2OracleTest {
    VmOracle private constant vm = VmOracle(address(uint160(uint256(keccak256("hevm cheat code")))));
    SobyaV2Factory private factory;
    SobyaV2Oracle private oracle;
    OracleMockToken private tokenA;
    OracleMockToken private tokenB;
    SobyaV2Pair private pair;

    function setUp() public {
        vm.warp(1_000_000);
        factory = new SobyaV2Factory();
        oracle = new SobyaV2Oracle(address(factory));
        tokenA = new OracleMockToken();
        tokenB = new OracleMockToken();
        address pairAddress = factory.createPair(address(tokenA), address(tokenB));
        pair = SobyaV2Pair(pairAddress);
        tokenA.mint(address(this), 1_000 ether);
        tokenB.mint(address(this), 1_000 ether);
        tokenA.transfer(pairAddress, 100 ether);
        tokenB.transfer(pairAddress, 100 ether);
        pair.mint(address(this));
    }

    function testRequiresInitialObservationAndMinimumWindow() public {
        address token0 = pair.token0();
        (bool uninitialized,) = address(oracle).staticcall(
            abi.encodeCall(oracle.consultPriceX112, (address(pair), token0))
        );
        require(!uninitialized, "UNINITIALIZED_ORACLE_ACCEPTED");

        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MIN_PERIOD() - 1);
        (bool tooSoon,) = address(oracle).staticcall(
            abi.encodeCall(oracle.consultPriceX112, (address(pair), token0))
        );
        require(!tooSoon, "SHORT_WINDOW_ACCEPTED");
    }

    function testEqualReservePoolReturnsOneToOneTwap() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MIN_PERIOD());
        address token0 = pair.token0();
        (uint256 averagePrice, uint32 elapsed) = oracle.consultPriceX112(address(pair), token0);
        require(elapsed == oracle.MIN_PERIOD(), "WRONG_WINDOW");
        require(averagePrice == 2 ** 112, "WRONG_ONE_TO_ONE_PRICE");
        (uint256 amountOut,) = oracle.consult(address(pair), token0, 1 ether);
        require(amountOut == 1 ether, "WRONG_ONE_TO_ONE_QUOTE");
    }

    function testTwapAveragesAcrossReserveChangeRatherThanSpot() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + 15 minutes);

        address token0 = pair.token0();
        OracleMockToken input = token0 == address(tokenA) ? tokenA : tokenB;

        input.transfer(address(pair), 10 ether);
        pair.swap(0, 9 ether, address(this));

        vm.warp(block.timestamp + 15 minutes);
        (uint256 averagePrice,) = oracle.consultPriceX112(address(pair), token0);
        require(averagePrice < 2 ** 112, "TWAP_IGNORED_PRICE_CHANGE");
        require(averagePrice > (2 ** 112) / 2, "TWAP_OUT_OF_EXPECTED_RANGE");
    }

    function testPublicUpdateCannotKeepResettingConsultWindow() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MIN_PERIOD());
        oracle.update(address(pair));

        (uint256 firstPrice, uint32 firstElapsed) =
            oracle.consultPriceX112(address(pair), pair.token0());
        require(firstPrice == 2 ** 112, "FIRST_CHECKPOINT_PRICE");
        require(firstElapsed == oracle.MIN_PERIOD(), "FIRST_CHECKPOINT_WINDOW");

        vm.warp(block.timestamp + oracle.MIN_PERIOD());
        oracle.update(address(pair));
        (uint256 nextPrice, uint32 nextElapsed) =
            oracle.consultPriceX112(address(pair), pair.token0());
        require(nextPrice == 2 ** 112, "NEXT_CHECKPOINT_PRICE");
        require(nextElapsed == oracle.MIN_PERIOD(), "NEXT_CHECKPOINT_WINDOW");
    }

    function testTimestampWrapKeepsTwapElapsedTimeCorrect() public {
        vm.warp((uint256(1) << 32) - 900);
        oracle.update(address(pair));
        vm.warp((uint256(1) << 32) + 900);
        (uint256 averagePrice, uint32 elapsed) =
            oracle.consultPriceX112(address(pair), pair.token0());
        require(elapsed == oracle.MIN_PERIOD(), "WRAP_WINDOW_INCORRECT");
        require(averagePrice == 2 ** 112, "WRAP_PRICE_INCORRECT");
    }

    function testToken1DirectionReturnsReciprocalTwap() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MIN_PERIOD());
        (uint256 averagePrice,) = oracle.consultPriceX112(address(pair), pair.token1());
        require(averagePrice == 2 ** 112, "TOKEN1_PRICE_INCORRECT");
    }

    function testHistoricalTwapRemainsReadableAfterPoolLosesAllLiquidity() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MIN_PERIOD());

        tokenA.burn(address(pair), tokenA.balanceOf(address(pair)));
        tokenB.burn(address(pair), tokenB.balanceOf(address(pair)));
        pair.sync();

        (uint256 averagePrice, uint32 elapsed) =
            oracle.consultPriceX112(address(pair), pair.token0());
        require(elapsed == oracle.MIN_PERIOD(), "EMPTY_POOL_WINDOW_INCORRECT");
        require(averagePrice == 2 ** 112, "EMPTY_POOL_HISTORICAL_PRICE_INCORRECT");

        (bool updateSucceeded,) = address(oracle).call(
            abi.encodeCall(oracle.update, (address(pair)))
        );
        require(!updateSucceeded, "EMPTY_POOL_NEW_OBSERVATION_ACCEPTED");
    }

    /// @dev Demonstrates that a manipulated reserve ratio contributes to the live TWAP
    ///      for the time it persists. This is an oracle-behavior regression, not an attack-cost proof.
    function testSustainedSpotManipulationMovesThirtyMinuteTwap() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + 15 minutes);

        address token0 = pair.token0();
        OracleMockToken input = token0 == address(tokenA) ? tokenA : tokenB;
        // Move the spot ratio by swapping token0 into the pool and taking token1 out.
        input.transfer(address(pair), 10 ether);
        pair.swap(0, 9 ether, address(this));

        vm.warp(block.timestamp + 15 minutes);
        (uint256 averagePrice, uint32 elapsed) =
            oracle.consultPriceX112(address(pair), token0);
        require(elapsed == 30 minutes, "MANIPULATION_WINDOW");
        // The first 15 minutes were at 1:1; the next 15 minutes accrued at 91/110.
        // A sustained reserve distortion therefore moves the 30-minute average materially.
        uint256 q112 = uint256(1) << 112;
        require(averagePrice < q112 * 95 / 100, "SUSTAINED_MOVE_NOT_REFLECTED");
        require(averagePrice > q112 * 90 / 100, "TWAP_MOVE_OUT_OF_EXPECTED_RANGE");
    }

    /// @dev Models a multi-interval reserve shock followed by reverse-flow arbitrage.
    ///      This checks TWAP response to a bounded sequence; it is not a proof of real-world attack cost.
    function testMultiIntervalManipulationAndReverseArbitrageAreReflectedInTwap() public {
        address token0 = pair.token0();
        OracleMockToken input0 = token0 == address(tokenA) ? tokenA : tokenB;
        OracleMockToken input1 = token0 == address(tokenA) ? tokenB : tokenA;

        oracle.update(address(pair));

        // First 10 minutes accrue at parity.
        vm.warp(block.timestamp + 10 minutes);

        // Distort token1/token0 from 1.0 toward 0.7 using the real pair swap path.
        input0.transfer(address(pair), 20 ether);
        pair.swap(0, 16 ether, address(this));

        // Second 10 minutes accrue at the distorted reserve ratio.
        vm.warp(block.timestamp + 10 minutes);

        // Model a reverse arbitrage flow that partially restores the ratio.
        input1.transfer(address(pair), 16 ether);
        pair.swap(12 ether, 0, address(this));

        // Third 10 minutes accrue after partial recovery.
        vm.warp(block.timestamp + 10 minutes);

        (uint256 averagePrice, uint32 elapsed) =
            oracle.consultPriceX112(address(pair), token0);
        uint256 q112 = uint256(1) << 112;
        require(elapsed == 30 minutes, "MULTI_INTERVAL_WINDOW");
        // The average must reflect both the distorted interval and subsequent recovery:
        // it is below parity, but above the first manipulated spot ratio (~0.7).
        require(averagePrice < q112 * 90 / 100, "TWAP_IGNORED_MANIPULATION");
        require(averagePrice > q112 * 85 / 100, "ARBITRAGE_RECOVERY_NOT_REFLECTED");
    }

    /// @dev Confirms that current reserve floors stop valuation after LP-side depth collapses,
    ///      and that a fresh observation window is required after depth is restored.
    function testMarketOracleFailsClosedBelowReserveFloorAndRecoversAfterFreshWindow() public {
        address soby = pair.token0();
        address susd = pair.token1();
        SOBYMarketOracle market = new SOBYMarketOracle(
            address(pair), address(oracle), soby, susd, 50 ether, 50 ether
        );

        oracle.update(address(pair));
        vm.warp(block.timestamp + 30 minutes);
        (uint256 initialPrice, uint32 initialElapsed) = market.sobyInSUSD();
        require(initialPrice == 1 ether && initialElapsed == 30 minutes, "INITIAL_MARKET_PRICE");

        // Exercise the actual LP burn path rather than editing reserves directly.
        uint256 lpBalance = pair.balanceOf(address(this));
        pair.transfer(address(pair), lpBalance);
        pair.burn(address(this));

        (bool thinPoolAccepted,) = address(market).staticcall(
            abi.encodeCall(market.sobyInSUSD, ())
        );
        require(!thinPoolAccepted, "THIN_POOL_VALUATION_ACCEPTED");

        // Re-seed both sides after the LP withdrawal, then require a fresh TWAP window.
        tokenA.mint(address(pair), 100 ether);
        tokenB.mint(address(pair), 100 ether);
        pair.mint(address(this));
        oracle.update(address(pair));
        vm.warp(block.timestamp + 30 minutes);
        // Roll the checkpoint so consult selects the post-restoration 30-minute interval.
        oracle.update(address(pair));
        (uint256 recoveredPrice, uint32 recoveredElapsed) = market.sobyInSUSD();
        require(recoveredPrice > 0, "MARKET_DID_NOT_RECOVER");
        require(recoveredElapsed == 30 minutes, "RECOVERY_WINDOW_NOT_FRESH");
    }

    function testRejectsInvalidToken() public {
        address unknownToken = address(0x1234);
        (bool ok,) = address(oracle).staticcall(
            abi.encodeCall(oracle.consultPriceX112, (address(pair), unknownToken))
        );
        require(!ok, "INVALID_TOKEN_ACCEPTED");
    }

    function testRejectsStaleObservation() public {
        oracle.update(address(pair));
        vm.warp(block.timestamp + oracle.MAX_PERIOD() + 1);
        (bool ok,) = address(oracle).staticcall(
            abi.encodeCall(oracle.consultPriceX112, (address(pair), pair.token0()))
        );
        require(!ok, "STALE_PRICE_ACCEPTED");
    }

    function testRejectsUnregisteredPair() public {
        (bool ok,) = address(oracle).call(
            abi.encodeCall(oracle.update, (address(this)))
        );
        require(!ok, "UNREGISTERED_PAIR_ACCEPTED");
    }
}
