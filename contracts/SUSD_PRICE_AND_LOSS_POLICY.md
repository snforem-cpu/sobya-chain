# SUSD valuation and loss-allocation policy

**Status:** Relative-market engineering design; no production activation.  
**Date:** 2026-11-30.

## 1. Valuation decision

The vault no longer requires an external SUSD/USD feed to calculate borrowing capacity. It compares both sides of the position in the same unit:

- WSOBY collateral is valued in SUSD using the validated SOBY/SUSD TWAP.
- Borrowed debt is already denominated in SUSD.
- LTV, position health, and liquidation therefore use SUSD units consistently.

This is a **relative collateral-credit model**, not a USD valuation model. The SOBY/SUSD ratio does not establish SUSD/USD and does not prove that SUSD is worth one dollar. The SUSD name and intended target are not a redemption promise.

## 2. Critical bootstrap limitation

Removing the external USD feed does not create a price or liquidity. The current valuation adapter still requires a valid SOBY/SUSD TWAP with a 30-minute to 2-hour observation window and the market oracle's minimum reserves on both sides.

If the SOBY/SUSD pool has not been seeded with real two-sided liquidity, or is too thin/stale/manipulable:
- the oracle returns invalid;
- new borrowing and debt-backed collateral withdrawals fail closed;
- liquidation is unavailable until a valid market observation exists;
- repayment remains available.

A fixed $1 assumption, a hard-coded SOBY/SUSD ratio, or an admin-entered price must not be described as a market price. This refactor removes the independent USD feed dependency; it does not solve a zero-liquidity bootstrap by itself.

### Bootstrap-specific collateral floor

The one-time bootstrap requires at least 100 WSOBY per SUSD by raw 18-decimal token units. This is a launch guard, not a price oracle or a universal safety guarantee. It was selected against the proposed 700,000 SOBY / 70,000 SUSD initial pool: 7,000,000 WSOBY escrowed against 70,000 SUSD debt begins at 1,000% collateralization (the 10% maximum-LTV boundary), above the 300% liquidation threshold. The previous 10:1 floor would begin at only 100% and could be immediately liquidatable. Any change to initial pool reserves or bootstrap amounts requires recalculating this position using the actual market ratio before release.

## 3. Risk controls

- Borrowing is limited by the configured LTV and global debt cap.
- New borrowing is blocked while recorded bad debt exists or the vault is paused.
- Debt-backed withdrawals re-check the current relative market valuation.
- Liquidation uses the same SOBY/SUSD TWAP and requires the liquidator to transfer actual SUSD.
- The oracle checks reserve depth, pair identity through the trusted TWAP/factory configuration, and observation duration.
- Thin, stale, unavailable, zero, or reverting market observations fail closed.
- The 10% LTV, 300% liquidation ratio, 5% incentive, reserve thresholds, and TWAP windows remain test parameters, not production-calibrated settings.

## 4. Loss allocation

1. Borrowers remain responsible for SUSD debt.
2. A liquidator must actually pay SUSD and receives only the corresponding WSOBY collateral.
3. Unpaid residual debt is recorded per account and globally.
4. New borrowing freezes while global bad debt remains.
5. Actual borrower or third-party SUSD repayments reduce debt and recorded deficits.
6. No unbacked minting, hidden write-off, forced socialization, or fictitious reserve is permitted.

Bad-debt accounting contains and exposes losses; it does not fund them. If no liquidator has SUSD or no market exists, the protocol cannot manufacture either.

## 5. Dollar-target boundary

A market-mediated soft $1 target remains an aspiration only. Relative SOBY/SUSD valuation cannot independently measure a dollar depeg. Repayment incentives may reduce outstanding supply when users choose to buy SUSD and repay, but this is voluntary and does not guarantee a price recovery. No $1 peg, floor, or redemption should be advertised without independent dollar price discovery and enforceable funded redemption.

## 6. Activation checklist

Before any public borrowing:
- [ ] A real SOBY/SUSD pool exists with independently verified two-sided depth and sustained activity.
- [ ] TWAP manipulation, reserve withdrawal, market gaps, staleness, and recovery are stress-tested against actual liquidity.
- [ ] Pair, factory, TWAP, token addresses, decimals, and constructor parameters are verified.
- [ ] LTV, liquidation ratio, bonus, debt cap, reserve thresholds, and TWAP windows are calibrated from observed conditions.
- [ ] Liquidator incentives and the ability to source SUSD are tested; no assumption of guaranteed bidders.
- [ ] Deployment, pause, monitoring, and key-control procedures are reviewed.

A paid audit or paid oracle subscription is not a prerequisite for continued development or internal testing. Passing tests does not prove solvency or a dollar peg.

## 7. Selected initial configuration (engineering decision)

Use this conservative launch profile for the first proposed pool; it is not a dollar peg and does not itself authorize deployment:

- Global immutable debt cap: **100,000 SUSD**.
- Immutable one-time bootstrap cap: **100,000 SUSD**.
- Initial bootstrap issuance: **70,000 SUSD** against **7,000,000 WSOBY** escrowed.
- Initial separate pool seed: **700,000 WSOBY + 70,000 SUSD**.
- Hold **300,000 SOBY** outside the pool as uncommitted liquidity reserve.
- Oracle minimum reserves: **350,000 WSOBY and 35,000 SUSD** (50% of the proposed initial reserves on each side).
- Keep max LTV **10%**, liquidation ratio **300%**, liquidation bonus **5%**, and the existing **30-minute to 2-hour** TWAP window.

The 50% reserve floor is intentionally conservative: if either side falls below it, new borrowing and debt-backed withdrawals should fail closed rather than weakening the threshold to preserve availability. It is a depth guard, not proof that the pool cannot be manipulated; actual trading depth, volume, TWAP behavior, and liquidator SUSD availability must still be observed. At the proposed pool ratio, the initial 7m/70k bootstrap starts at 1,000% collateralization, exactly 10% LTV. The 100k global cap leaves at most 30k theoretical headroom after the bootstrap, but the LTV check remains independently binding.

All values use 18-decimal raw units in Foundry environment variables. These are the selected engineering inputs for the next release-preparation stage; they do not unlock either script, merge the PR, create liquidity, mint tokens, or authorize a mainnet transaction.
