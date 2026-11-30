# SUSD relative-market valuation policy

## Decision

The current engineering direction removes the external SUSD/USD oracle requirement from vault collateral accounting. The vault values WSOBY in SUSD using the SOBY/SUSD TWAP and compares that value directly with SUSD-denominated debt.

The relevant interface is:

`collateralPriceSUSDWad() -> (priceWad, valid)`

The separate `liquidationPriceSUSDWad()` path uses the same validated market ratio for liquidation settlement.

## What this means

- The vault can calculate relative collateralization without an external USD price feed.
- The SOBY/SUSD ratio is not an SUSD/USD price.
- SUSD is not thereby guaranteed to equal, redeem for, or remain near one US dollar.
- The protocol cannot infer a dollar value from the SUSD ticker or intended target.

## Market dependency and fail-closed behavior

The adapter requires a valid SOBY/SUSD TWAP within its configured observation window. The market oracle also enforces canonical pair identity and minimum reserve thresholds.

If there is no real two-sided pool liquidity, or the pool is thin, stale, unavailable, or manipulated:
- borrowing and debt-backed withdrawals are rejected;
- liquidation is rejected if its market TWAP is invalid;
- repayment remains available.

A fixed ratio or admin-entered constant is not an independent market observation and must not be used as a fake bootstrap price.

## Risk and activation

The current 10% LTV, 300% liquidation ratio, 5% bonus, debt cap, and TWAP/reserve settings are test defaults only. They require calibration against actual pool depth, volume, volatility, and liquidator behavior before activation.

No funded reserve or dollar-redemption facility is established. Bad debt is recorded and freezes borrowing; it is not funded or erased. No contract deployment, irreversible SUSD vault binding, or public borrowing activation is authorized by this policy.
