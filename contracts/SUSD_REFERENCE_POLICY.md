# SUSD unit-of-account and relative-market valuation policy

## Selected protocol convention

SUSD is defined by SOBYA as the protocol's dollar-denominated unit of account: **1 SUSD represents $1 for internal accounting and debt denomination**. The SOBY/SUSD pool is then the market used to discover SOBY's value in SUSD. No external SOBY/USD feed is used by this relative valuation path.

This convention is the system's accounting definition. It is not, by itself, a promise that a holder can redeem SUSD for one US dollar or that every external market will trade SUSD at $1.

## Price path

- The canonical SOBY/SUSD pair and its TWAP provide the observed number of SUSD for one SOBY.
- If the pool ratio is 10 SOBY per SUSD, the implied pool quote is 0.10 SUSD per SOBY.
- If it changes to 5 SOBY per SUSD, the implied quote is 0.20 SUSD per SOBY.
- If it changes to 20 SOBY per SUSD, the implied quote is 0.05 SUSD per SOBY.
- The vault compares WSOBY collateral value and SUSD debt in this same SUSD denomination.

The relevant interfaces are `sobyInSUSD()`, `collateralPriceSUSDWad()`, and `liquidationPriceSUSDWad()`.

## Market validation and fail-closed behavior

The market oracle validates pair token identity, minimum reserves, quote decimals, and the TWAP observation. The valuation adapter accepts observations only from 30 minutes through 2 hours.

If the pool is unseeded, thin, stale, unavailable, or reverting:
- new borrowing and debt-backed withdrawals are rejected;
- liquidation is rejected when its required TWAP is invalid;
- repayment remains available.

The pool ratio is not reused to claim that SUSD itself has independently traded at $1. That would be circular. SUSD's $1 value here is the protocol's unit-of-account convention, while SOBY's relative market quote is derived from the pool.

## Risk and activation

The current 10% LTV, 300% liquidation ratio, 5% bonus, debt cap, and reserve thresholds are engineering launch parameters, not proof of solvency or market depth. Actual pool liquidity, TWAP manipulation resistance, liquidator SUSD availability, and operational controls must be verified before public activation.

No dollar redemption facility or cash reserve is created by this design. The protocol must not advertise guaranteed external $1 redemption or guaranteed market price.
