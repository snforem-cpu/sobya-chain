// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Arithmetic regression for the proposed 1,000,000 SOBY / 100,000 SUSD seed.
/// @dev This is a constant-product spot-impact calculation, NOT a TWAP attack simulation,
///      economic security proof, or assertion that the pool has USD-denominated depth.
contract SOBYLiquidityRiskTest {
    uint256 private constant WAD = 1e18;

    function testProposedSeedHasLowSpotDepthAgainstSUSDInflow() public pure {
        uint256 reserveSoby = 1_000_000 * WAD;
        uint256 reserveSusd = 100_000 * WAD;
        uint256 susdIn = 2_500 * WAD;

        // Match the existing SOBYA V2 0.30% swap fee (997 / 1000).
        uint256 amountInWithFee = susdIn * 997;
        uint256 sobyOut = amountInWithFee * reserveSoby
            / (reserveSusd * 1_000 + amountInWithFee);

        uint256 newReserveSoby = reserveSoby - sobyOut;
        uint256 newReserveSusd = reserveSusd + susdIn;

        // Compare SUSD-per-SOBY spot price before and after the swap.
        // A 5%+ movement from a single 2,500 SUSD trade is a warning signal,
        // not a full oracle manipulation-cost model.
        require(
            newReserveSusd * reserveSoby * 10_000
                >= reserveSusd * newReserveSoby * 10_500,
            "RISK_TEST: EXPECTED_AT_LEAST_5_PERCENT_SPOT_MOVE"
        );
    }

    function testOnePercentOfSUSDReserveMovesSpotByMoreThanTwoPercent() public pure {
        uint256 reserveSoby = 1_000_000 * WAD;
        uint256 reserveSusd = 100_000 * WAD;
        uint256 susdIn = reserveSusd / 100;

        uint256 amountInWithFee = susdIn * 997;
        uint256 sobyOut = amountInWithFee * reserveSoby
            / (reserveSusd * 1_000 + amountInWithFee);

        uint256 newReserveSoby = reserveSoby - sobyOut;
        uint256 newReserveSusd = reserveSusd + susdIn;

        require(
            newReserveSusd * reserveSoby * 100
                > reserveSusd * newReserveSoby * 102,
            "RISK_TEST: EXPECTED_MORE_THAN_TWO_PERCENT_SPOT_MOVE"
        );
    }
}
