# SUSD price-reference and loss-allocation decision

**Status:** Engineering decision for the SUSD foundation PR  
**Date:** 2026-11-30  
**Scope:** Design and activation policy only. This document does not authorize deployment, vault configuration, or borrowing.

## 1. Decision: do not manufacture a dollar price

The SOBY/SUSD pool provides a market ratio (SUSD per SOBY). It cannot independently establish SUSD/USD. Multiplying that ratio by an assumed $1 SUSD price would be circular and is prohibited.

No production-grade, independent SUSD/USD source or funded dollar-redemption facility has been demonstrated for SOBYA at this stage. Therefore:
- Do not deploy a production valuation adapter that returns a hard-coded 1e18.
- Do not treat an admin-entered constant, token name, intended peg, last trade, or the SOBY/SUSD pool as an independent USD reference.
- Keep borrowing and debt-backed collateral withdrawals fail-closed while the independent reference is unavailable, stale, thin, divergent, or invalid.
- Repayment remains available during oracle outages and pauses.
- Liquidation may use only the separately validated SOBY/SUSD TWAP to settle SUSD-denominated debt; this is not a dollar valuation or a $1 recovery promise.

This is a deliberate no-fake-price decision, not a requirement to buy an oracle service.

## 2. Future eligible reference designs

A production reference can be enabled only after its source and assumptions are technically verified. Candidate designs, in preferred order:

1. **Independent SUSD/USD market TWAP:** a market that is not the SOBY/SUSD pool, with a canonical pair, meaningful two-sided liquidity, minimum reserve/depth and trading-volume requirements, a sufficiently long TWAP, freshness bounds, manipulation/circuit-breaker checks, and a documented response to liquidity withdrawal. A pool with no real liquidity does not qualify.
2. **Independent oracle quorum:** multiple operationally independent reporters publishing SUSD/USD observations, with a defined quorum/median, timestamp and deviation checks, signer rotation/revocation, monitoring, and a documented trust and failure model. A single admin key or a single reporter does not qualify.
3. **Enforceable redemption reference:** a legally and operationally enforceable redemption mechanism with assets actually available to satisfy redemptions. A promise or unbacked contract function is not sufficient.

The chosen adapter must expose the existing `susdUsdPriceWad()` interface or a reviewed compatible adapter. Its provenance, decimals, timestamp semantics, update permissions, and failure behavior must be verified before it is wired into `SOBYCompositeValuation`.

A future reference must not be enabled merely because it returns a plausible number. Source independence and economic liquidity are separate requirements.

## 3. SUSD/USD failure policy

The composite valuation continues to require both:
- a valid, sufficiently deep SOBY/SUSD TWAP; and
- a valid independent SUSD/USD reference.

If either input is missing, stale, out of range, or reverts:
- new borrowing is rejected;
- debt-backed collateral withdrawals are rejected;
- repayment remains open;
- liquidation remains available only if its own SOBY/SUSD TWAP is valid and the position is liquidatable;
- no fallback to $1, spot reserves, last trade, or administrator input is allowed.

The deviation band is a circuit breaker for borrowing/withdrawal valuation. It is not a peg mechanism.

## 4. Decision: explicit loss waterfall, with no fictitious backstop

The current no-capital launch design uses the following loss waterfall:

1. **Borrower debt remains the primary obligation.** Repayments by the borrower or third parties reduce recorded debt.
2. **Collateral liquidation is limited to what can actually be settled.** A liquidator must provide real SUSD and receives the corresponding WSOBY. The protocol does not invent bidders, SUSD liquidity, or sale proceeds.
3. **Residual deficit is recorded, not hidden.** Exhausted or non-liquidatable residual debt is tracked per account and globally. New borrowing stays frozen while recorded bad debt remains.
4. **Actual repayments reduce the deficit.** No SUSD is minted to cover a shortfall, and no debt is erased merely to make accounting appear solvent.
5. **Future protocol reserve:** if SOBYA later earns real fees/revenue, governance may allocate a disclosed portion to a segregated reserve. That reserve counts as loss-absorbing capital only after the assets are actually deposited, withdraw controls are defined, and the reserve's denomination and market risk are disclosed. It is zero until funded.
6. **No automatic socialization:** do not dilute SUSD holders, mint unbacked SUSD, seize unrelated users' collateral, or promise $1 redemption to cover a deficit without a separately approved and funded mechanism.

## 5. What this design does and does not guarantee

It does:
- prevent the SOBY/SUSD pool from being misrepresented as a USD oracle;
- fail closed for borrowing when independent valuation is unavailable;
- preserve repayment and separately priced liquidation paths;
- make deficits visible and stop additional borrowing while deficits remain;
- avoid creating fictitious reserves or dollar redemption promises.

It does not:
- guarantee SUSD trades at $1;
- guarantee that a liquidator will exist or have SUSD;
- guarantee recovery of bad debt;
- create dollar liquidity or a redemption reserve;
- make a no-capital launch equivalent to a fully collateralized stablecoin.

## 6. Activation checklist (engineering gates, not paid-audit prerequisites)

Before enabling real borrowing:
- [ ] A qualifying independent SUSD/USD source is deployed and its provenance, liquidity, decimals, timestamps, and failure behavior are verified.
- [ ] The configured market pair, TWAP oracle, factory, and reference adapter addresses are verified as one coherent deployment.
- [ ] The loss policy is reflected in the deployed contracts and public documentation; any reserve is counted only when funded.
- [ ] Debt cap and risk parameters are set conservatively for observed liquidity, not copied from test defaults.
- [ ] Pause, recovery, monitoring, and key-control procedures are exercised.
- [ ] The exact deployed bytecode and constructor/configuration values are checked against the reviewed source.

These are engineering and economic safety checks. A paid independent audit is not a prerequisite imposed by this project decision. Additional independent review is beneficial when available, but lack of an audit budget must not stop development, testing, or documentation. Passing internal tests is not represented as a guarantee of safety.

## 7. Current project state

At this decision's date, no qualifying independent SUSD/USD source, enforceable dollar redemption facility, or funded loss reserve has been established. Accordingly, SUSD remains a tested engineering foundation, not an activated dollar stablecoin. Keep production borrowing disabled until the relevant gates above are genuinely satisfied.


## Debt-unit consistency hardening

SUSD liabilities are denominated in SUSD, while the collateral risk limit is expressed in USD. The vault therefore converts outstanding and proposed SUSD debt to USD using the validated independent SUSD/USD reference before applying LTV. Debt valuation rounds upward; collateral valuation rounds downward. The same conversion is used when checking debt-backed withdrawals and reporting the collateral ratio. This is important even inside the allowed upper deviation band: at $1.05 per SUSD, 2 SUSD is $2.10 of debt, not $2.00. If the SUSD/USD reference is stale, future-dated, outside its allowed band, or unavailable, new borrowing and debt-backed withdrawals fail closed. Repayment remains available.
