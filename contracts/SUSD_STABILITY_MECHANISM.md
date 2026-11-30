# SUSD stability mechanism — architecture decision

**Status:** Step 4 design decision  
**Date:** 2026-11-30  
**Applies to:** SUSD Foundation PR #106  
**Deployment authority:** None. This document does not authorize deployment, vault configuration, or public borrowing.

## 1. Decision

SUSD will use a **conservative, SOBY-collateralized debt model with a market-mediated soft $1 target**. It will not use an uncollateralized algorithmic expansion/contraction model, rebasing, reflexive seigniorage, or a promise of guaranteed $1 redemption.

SUSD is a debt token minted only against WSOBY collateral under conservative limits. It is burned when debt is repaid or settled by a liquidator. The protocol's stability tools are:
- restricted and collateral-backed issuance;
- borrower repayment at the one-SUSD debt unit;
- market-driven repayment incentives when SUSD trades below its target;
- controlled new issuance when SUSD trades above target and all collateral/oracle conditions are healthy;
- liquidation and global issuance freezes when risk limits are breached;
- transparent deficit accounting.

This is a **soft target**, not a hard peg, not a dollar claim, and not a guarantee that SUSD can always be sold or redeemed for $1.

## 2. Why this design

A stable price needs an external value reference and arbitrage capacity. A token contract cannot manufacture either. An algorithm that expands supply when price is high and contracts it when price is low is especially unsafe without a liquid secondary market, a funded redemption path, and independent price data. It can amplify a run and transfer losses to later holders.

The SOBY/SUSD pool alone cannot anchor SUSD to USD: it gives only the exchange ratio between SOBY and SUSD. Treating SUSD as $1 to price SOBY from that same pair is circular.

The selected design therefore avoids claiming a peg until independent price discovery and actual market depth exist. It can be developed and tested without buying an oracle subscription or depositing a dollar reserve, but that does not mean it can create dollar liquidity from nothing.

## 3. Issuance and debt rules

1. Only the configured vault may mint SUSD.
2. Minting requires WSOBY collateral and a valid independent USD valuation path. No hard-coded SUSD=$1 fallback is allowed.
3. Initial test parameters remain conservative: maximum LTV 10%, liquidation collateral ratio at least 300%, liquidation incentive at most 5%, and a small deployment-configured global debt ceiling. These are test starting points, not production-calibrated parameters.
4. Borrowing is rejected if the independent reference is missing, stale, outside the configured deviation band, or otherwise invalid; if the vault is paused; if global bad debt is nonzero; or if the debt ceiling would be exceeded.
5. SUSD debt is denominated in SUSD units. A borrower closes debt by returning and burning the same number of SUSD units, subject to the contract's exact accounting. Repayment remains open during oracle failures and pauses.
6. There is no automatic rebasing, supply expansion, supply contraction, or algorithmic reward funded by newly minted SUSD.

## 4. Soft-peg response bands

The following are **proposed operating bands for simulation and governance review**, not production promises or calibrated thresholds:

| Observed independent SUSD/USD price | Protocol response |
| --- | --- |
| $0.99–$1.01 | Normal risk checks; issuance remains subject to collateral, oracle, debt-cap, and pause controls. |
| Below $0.99 | Tighten or pause new issuance; keep repayment open. Do not mint rewards or promise buybacks. |
| Below $0.95 | Emergency issuance pause; publish the observed price and reason; keep repayment open; allow liquidation only under its separately valid SOBY/SUSD TWAP and position rules. |
| Above $1.01 | Permit only otherwise-valid, collateralized issuance within the debt ceiling. No automatic supply expansion or price-targeting mint. |
| Above $1.05 | Review source integrity, market depth, and manipulation risk before relaxing any issuance limit. Do not change collateral parameters automatically. |

The first issuance circuit-breaker is now implemented in `SOBYCompositeValuation`: an independent SUSD/USD observation below $0.99 invalidates collateral valuation and therefore blocks new borrowing and debt-backed withdrawals; repayment remains outside this valuation path. Above $1.01, issuance can remain available only while the observation is within the separately configured upper deviation ceiling (constructor maximum 5%). Exceeding that ceiling fails closed. This asymmetric guard is not a full autonomous market controller, does not execute buybacks, and does not guarantee a peg. Its behavior is covered by explicit below-target, above-target, and upper-ceiling tests. The live thresholds must still be reviewed against a real independent source and market data before activation.

## 5. How the market can move toward the target

### If SUSD trades below $1

- Existing borrowers may buy SUSD below the debt unit and repay their SUSD debt, burning the returned tokens and reducing supply.
- Third parties may repay another account's debt where permitted by the vault.
- Lower issuance and a smaller outstanding debt base can reduce sell pressure.
- These are voluntary market incentives. They do not guarantee buyers, liquidity, or a return to $1.

### If SUSD trades above $1

- A borrower may deposit more WSOBY and mint additional SUSD if the independent collateral valuation is valid, the position remains within LTV, the global debt ceiling has room, and no pause or bad-debt freeze applies.
- The new supply may ease scarcity if borrowers choose to sell it into a liquid market.
- This is not an automatic market-making operation and does not guarantee a ceiling price.

### If the market is illiquid or the price source fails

- Do not infer a price from a thin spot pool or a single last trade.
- Stop new issuance and debt-backed collateral withdrawals.
- Keep repayment available.
- Keep liquidation available only if the independent liquidation TWAP itself is valid, deep enough, and within its observation window.
- Do not claim the peg is defended.

## 6. Liquidation and loss containment

- Liquidation settles SUSD debt against WSOBY using the independently validated SOBY/SUSD TWAP. That TWAP is denominated in SUSD and is not a USD oracle.
- A liquidator must actually provide SUSD. The protocol cannot create a liquidator or SUSD liquidity.
- Seize only the collateral corresponding to the amount actually repaid, respecting the configured bonus and rounding rules.
- Never transfer residual dust for free.
- Record residual bad debt explicitly and freeze new issuance while bad debt remains.
- Repayment of recorded debt must be accounted for exactly once. The implementation must distinguish outstanding borrower debt from already-classified bad debt so that repayments cannot underflow aggregate debt or double-count liabilities.
- No unbacked SUSD mint, hidden write-off, forced loss transfer to unrelated users, or fictitious reserve is permitted.

## 7. Liquidity bootstrap: what is and is not possible without capital

The protocol can create SUSD debt units against deposited WSOBY without a pre-funded dollar reserve. That is **issuance capacity**, not market liquidity.

Without someone contributing assets to a trading pool, there is no executable secondary market and no reliable market price. The protocol must not advertise an active SUSD peg market until actual two-sided liquidity exists.

A capital-free sequence can be:
1. Deploy/test the contracts without public borrowing.
2. Establish a valid independent valuation source and a tightly capped, permissioned pilot only after its source and controls are verified.
3. Let willing participants provide WSOBY collateral and mint only within the cap.
4. Have participants voluntarily supply SUSD and SOBY (or another real counter-asset) to a disclosed DEX pool. LPs bear impermanent-loss and market risk; the protocol must not imply otherwise.
5. Increase caps only after sustained depth, volume, oracle integrity, liquidation execution, and deficit behavior have been observed.

If nobody supplies the second asset, the DEX cannot have meaningful liquidity. No algorithm can remove that constraint. Do not use protocol-owned unbacked tokens to simulate depth.

## 8. Required independent inputs

Before real issuance:
- an independently justified SOBY/USD collateral valuation path (the current composite design derives it from SOBY/SUSD and independent SUSD/USD);
- an independent SUSD/USD market reference or equivalent source for observing the target deviation;
- a separate, sufficiently deep SOBY/SUSD TWAP for liquidation;
- verified pair/factory/TWAP/reference addresses, token decimals, timestamps, freshness, source independence, and failure behavior.

If any required source is unavailable, stale, thin, circular, or invalid, issuance remains disabled. This is an economic/oracle gate, not a paid-audit requirement.

## 9. Implementation and test acceptance criteria

Before treating the mechanism as implemented:
- [x] No mint path bypasses the collateral vault or global debt cap; SUSD mint/burn is vault-only and the vault enforces its global debt ceiling.
- [x] No price fallback assumes SUSD=$1 or uses the SOBY/SUSD pair as its own USD reference.
- [x] Below-target circuit breaker blocks new issuance below $0.99; repayment remains available through a separate vault path.
- [x] Above-target valuation is accepted only within the configured upper deviation ceiling; actual issuance remains subject to WSOBY collateral, LTV, global debt cap, pause, and bad-debt checks.
- [x] Unit tests cover below-target rejection, controlled above-target acceptance, upper-deviation rejection, stale/failing references, and short TWAP rejection; broader vault outage/recovery tests remain in the suite.
- [x] Borrowing remains frozen while bad debt exists; tests cover one and multiple insolvent accounts.
- [x] Repayment against normal debt and recorded bad debt updates per-account debt, total debt, and total bad debt without underflow or double counting, including third-party and partial repayment.
- [x] Liquidation remains independent of the SUSD/USD deviation check but requires its own valid market TWAP and actual SUSD payment.
- [x] No test describes a market-price movement as a guaranteed peg or redemption.
- [x] Pilot limits are conservative test defaults and can be paused without disabling repayment.
- [x] Vault LTV checks convert SUSD-denominated debt into USD using the validated live SUSD/USD reference; debt rounds up and collateral value rounds down. Regression tests cover above-$1 SUSD and a price move after borrowing.
- [x] Borrowing, debt-backed withdrawals, repayment, liquidation, pause, and deficit-recovery paths have regression/stateful coverage.

## 10. Final statement

The selected SUSD design is a collateralized debt token with a market-mediated soft target. It prioritizes solvency containment over defending an arbitrary price at all costs. It can be engineered without paid services or initial dollar reserves, but it cannot guarantee $1, manufacture secondary liquidity, or guarantee liquidation in a market with no SUSD bidders.

**Step 4 design decision is complete.** Implementation hardening and validation remain engineering work; no production activation is authorized by this document.


## Step 5 — implementation hardening and final internal review

The vault now values its liabilities in the same USD unit as the collateral before applying LTV. Because the debt is denominated in SUSD, the vault obtains a separately validated SUSD/USD unit price and computes the USD value of debt using upward rounding. Collateral value is rounded down. This avoids treating 1 SUSD as exactly $1 when the permitted reference band allows a small premium above $1. Debt-backed withdrawals and the read-only position health ratio use the same unit conversion.

Regression coverage includes:
- borrowing at a $1.05 SUSD reference: a position cannot exceed its USD-denominated LTV merely because SUSD is above $1;
- refusing a collateral withdrawal after SUSD appreciates and the remaining collateral no longer supports the USD value of debt;
- rejecting stale and future SUSD/USD timestamps in the debt-unit valuation interface;
- stateful aggregate debt, bad-debt, and collateral invariants across mixed operations, oracle outages/recovery, multiple accounts, partial liquidations, and third-party repayments.

This completes the current internal engineering hardening step on the PR branch. It does not supply the missing independent production SUSD/USD source, external SUSD liquidity, liquidators, a funded loss reserve, calibrated live-market risk parameters, or an independent security audit. No paid audit is a prerequisite to continuing development. No deployment, one-time vault binding, or public borrowing activation is authorized.
