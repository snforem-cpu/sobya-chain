# SUSD stability and collateral-credit mechanism

## 1. Selected model

SUSD is a non-rebasing token issued as debt against WSOBY collateral. The vault uses **relative SOBY/SUSD market valuation** rather than requiring an external SUSD/USD feed to calculate collateralization.

This enables development of a SOBY-backed credit system without an initial dollar reserve or paid USD-oracle service. It does not make SUSD a guaranteed dollar stablecoin.

## 2. Issuance and debt accounting

1. Only the configured vault can mint or burn SUSD.
2. A borrower deposits WSOBY and may borrow SUSD only while the SOBY/SUSD market TWAP is valid, the position is within LTV, the global debt cap has room, the vault is not paused, and no bad debt is outstanding.
3. Collateral value and debt are both denominated in SUSD for the LTV comparison.
4. Debt-backed withdrawals re-check the same market valuation.
5. Repayment burns SUSD and remains available during oracle outages and pause.
6. No uncollateralized minting, rebasing, or automatic supply expansion/contraction is used.

## 3. Market-based adjustment (not a peg controller)

- If SUSD trades below a user's debt unit, borrowers or third parties may choose to buy SUSD and repay debt, reducing outstanding supply.
- If SUSD trades above its debt unit, additional SUSD can be borrowed only against real WSOBY collateral and within risk limits.
- These incentives are voluntary. They do not guarantee buyers, liquidity, a $1 price, or redemption.

The protocol does not conduct unfunded buybacks or claim that a market ratio is a dollar reference.

## 4. Market oracle and zero-liquidity boundary

The valuation adapter requires a valid SOBY/SUSD TWAP observed for at least 30 minutes and no more than 2 hours. The underlying market oracle checks pair identity and minimum reserves.

**No pool depth means no usable price.** If the pair is unseeded, too thin, stale, manipulated, or unavailable, borrowing and debt-backed withdrawals fail closed. Repayment remains open; liquidation also requires a valid TWAP and an actual SUSD-paying liquidator.

This is an important remaining bootstrap constraint: removing the external USD feed does not manufacture the initial SOBY/SUSD market or its two-sided liquidity. A fixed $1 or hard-coded exchange ratio is not an acceptable substitute for a real market observation.

## 5. Liquidation and loss containment

- Liquidation settles SUSD debt against WSOBY using the validated SOBY/SUSD TWAP.
- The liquidator must transfer actual SUSD and receives only collateral corresponding to the amount repaid.
- Residual debt is recorded per account and globally; new borrowing freezes while bad debt remains.
- Actual SUSD repayments reduce the deficit. No unrelated user's collateral is seized and no deficit is hidden or erased.
- If there are no liquidators or no SUSD available, the protocol cannot create them.

This is loss containment, not a funded backstop.

## 6. Risk parameters

The existing 10% LTV, 300% liquidation ratio, 5% bonus, global debt cap, reserve-depth thresholds, and TWAP windows are test starting points only. They must not be treated as production-calibrated values. Stress testing must include rapid SOBY declines, thin liquidity, liquidity withdrawal, oracle outage/recovery, partial liquidations, dust, and no-bidder conditions.

## 7. What SUSD does and does not promise

SUSD is intended to be useful as an internal SOBYA credit/payment unit. The current design does not prove or guarantee that one SUSD equals one US dollar, can be redeemed for one dollar, or can always be sold. A genuine dollar peg requires independent dollar price discovery and an enforceable, funded redemption or arbitrage mechanism.

No contract deployment, one-time vault binding, or public borrowing activation is authorized by this design document.
