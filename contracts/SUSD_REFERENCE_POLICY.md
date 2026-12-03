# SUSD unit-of-account and relative-market valuation policy

## Selected protocol convention

SUSD is defined by SOBYA as the protocol's dollar-denominated unit of account: **1 SUSD represents $1 for internal accounting and debt denomination**. The SOBY/SUSD pool is then the market used to discover SOBY's value in SUSD. No external SOBY/USD feed is used by this relative valuation path.

This convention defines the protocol's accounting target. External SUSD market pricing is a separate observation and should not be inferred from the SOBY/SUSD pair.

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

The pool ratio is used only to derive SOBY's relative market quote in SUSD. SUSD's $1 value is the protocol's unit-of-account convention; the pair does not serve as an independent SUSD/USD price source.

## Risk and activation

The current 10% LTV, 300% liquidation ratio, 5% bonus, debt cap, and reserve thresholds are engineering launch parameters, not proof of solvency or market depth. Actual pool liquidity, TWAP manipulation resistance, liquidator SUSD availability, and operational controls must be verified before public activation.

The design defines protocol accounting and collateralized supply controls. Any external reserve or redemption facility is a separate product feature and must be documented only after its implementation and operation are verified.
