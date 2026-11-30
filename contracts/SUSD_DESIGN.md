# SOBYA USD (SUSD) — foundation and risk boundaries

## Economic roles

- SOBY remains the native economic asset and required payment asset for SOBYA services.
- SUSD is a separate, non-rebasing 18-decimal token intended to target one US dollar.
- No mechanism here caps SOBY's market price or automatically sells collateralized SOBY.
- A SOBY/SUSD pool reports only the market ratio **SUSD per SOBY**. It cannot prove that SUSD is worth one US dollar.
- SUSD has no cash reserve, redemption promise, or guaranteed $1 floor in this implementation. A target price is not a guarantee.

## Files included in this PR

- `SUSD.sol`: ERC-20-compatible token with a one-time vault binding. Only that vault can mint or burn. The deployer cannot replace the configured vault.
- `SOBYMarketOracle.sol`: reads the SOBYA V2 TWAP for the configured SOBY/SUSD pair, checks minimum reserves on both sides, and reports SUSD per SOBY normalized to 18 decimals. The TWAP contract validates that the pair belongs to its configured factory.
- `SOBYCompositeValuation.sol`: combines the SOBY/SUSD TWAP with a separate SUSD/USD reference, rejects stale references, short TWAP windows, and SUSD deviations outside a configured band. It is only a composition adapter; it does not create or guarantee the independent reference.
- `SOBYVault.sol`: implements WSOBY collateral accounting, capped SUSD borrowing, repayment, collateral withdrawal, and SUSD-funded liquidation. Liquidation transfers WSOBY to the liquidator; it does not execute a market sale.
- Tests cover SUSD authorization/accounting, basic vault flows and fail-closed behavior, and SOBY/SUSD oracle reserve/decimal guards.

## Critical valuation boundary

The SOBY/SUSD pair is circular as a USD reference. It can report SUSD per SOBY, but cannot independently establish SUSD/USD.

The vault accepts an immutable `ISOBYUSDValuation` adapter and only allows borrowing or debt-backed withdrawals when that adapter returns a valid, nonzero price. `SOBYCompositeValuation.sol` implements the composition logic, but its `ISUSDUSDReference` input is only an interface. It does not provide a real market feed, reserve, redemption right, or independently verified price. A malicious, misconfigured, stale, thin, or circular reference can make the vault unsafe even though the adapter checks timestamps and a deviation band.

**No production SUSD/USD reference source is included in this PR.** Do not deploy a vault for public borrowing or configure the SUSD token to it until a real independent source is selected, its trust/liquidity assumptions are documented, and manipulation, staleness, outages, and market divergence are tested. The adapter's 1-dollar deviation band is a rejection guard, not a mechanism that keeps SUSD at $1.

## Current code versus production readiness

The vault source includes a borrowing entrypoint and a liquidation path, but their presence is not approval to enable them in production. No production vault, valuation adapter, SUSD token, or SUSD liquidity pool is deployed by this PR. No live DEX configuration is changed.

Before public borrowing, the next review must resolve at least:

1. A real independent SUSD/USD source and manipulation-resistant composite collateral valuation, including the actual USD value of SUSD debt.
2. A defensible SUSD stabilization/redemption mechanism, or explicit disclosure that SUSD can trade below/above $1 with no redemption guarantee.
3. Bad-debt handling when collateral value is insufficient or liquidation cannot execute.
4. Liquidation incentives, partial-liquidation behavior, minimum debt sizes, and stress scenarios during gaps or market closures.
5. Oracle source authentication, freshness, depth, divergence limits, and fail-closed recovery behavior.
6. Pause authority and emergency procedures that do not unnecessarily block debt repayment or trap healthy users.
7. Independent smart-contract audit and chain-specific integration tests before any mainnet deployment.

## Economic safety invariants

1. No admin mint path; mint/burn authority belongs only to the configured vault.
2. No automatic market sale of user SOBY collateral to defend SUSD.
3. No borrowing against an unverified or circular USD valuation.
4. Repayment remains available during oracle outages and emergency pause.
5. Use conservative collateral haircuts, global/per-account debt caps, and upward rounding for debt/collateral calculations.
6. Keep SOBY service-fee demand separate from SUSD stabilization accounting; never mint SOBY to cover SUSD losses.
7. Any future stability reserve must consist of assets actually received and controlled, not projected service revenue, future demand, or promises.
8. Do not describe SUSD as guaranteed to equal or redeem for one US dollar unless enforceable backing and redemption actually exist.

## Vault insolvency containment added for review

The vault now caps each liquidation to the amount supportable by the collateral actually held. If a position's collateral is fully exhausted while debt remains, the remaining debt is recorded in `badDebtByAccount` and `totalBadDebt`, with an auditable event. If only residual collateral dust remains and it cannot support even 1 wei of SUSD repayment, that dust stays escrowed (it is never swept to the liquidator for free) and the remaining debt is recorded as a deficit. A later market-price recovery may make the retained dust liquidatable. The contract never transfers more WSOBY than the position owns or transfers residual dust without corresponding SUSD repayment.

While `totalBadDebt > 0`, all new borrowing is globally blocked. Repayment remains available during pauses and oracle outages; actual SUSD repayment reduces the recorded deficit. Borrowing can resume only after the recorded deficit has been fully repaid with SUSD. This is a containment rule, not a source of funds: it does not guarantee that anyone will have or supply SUSD to repay the deficit, and it does not guarantee a $1 market price.

The liquidation path does not depend on the independent SUSD/USD reference or its $1 deviation band: it uses the separately validated SOBY/SUSD TWAP to settle both debt and collateral in SUSD units. Thus a SUSD depeg alone does not disable liquidation. It still requires a valid, sufficiently deep, time-bounded market TWAP and an external liquidator willing and able to pay SUSD; a failed/stale/thin market TWAP still stops liquidation safely. If there are no liquidators or no SUSD available, the contract cannot create them. Residual debt remains outstanding and visible rather than being silently erased.

## Deployment sequence constraint

SUSD's vault binding is one-time and irreversible. The intended deployment sequence must therefore be simulated and reviewed carefully: deploy the SUSD token, deploy the final vault with its immutable dependencies and parameters, then configure that exact vault once. Any mistake in the configured vault can permanently strand the mint/burn authority. Never configure it to a test, placeholder, or unreviewed contract.


## Proposed no-external-liquidity launch boundary

There is no mathematically sound way to guarantee a redeemable $1 SUSD claim using only volatile SOBY collateral, with no reserve, no committed buyers, and no independent redemption facility. A higher collateral ratio reduces risk but cannot eliminate a discontinuous or near-total SOBY price collapse. A Stability Pool funded with SUSD is not a bootstrap solution unless someone first supplies SUSD and accepts the loss risk.

Accordingly, the safe launch decision is:

1. **Do not enable public SUSD borrowing or advertise a $1 redemption guarantee** while there is no independent SUSD/USD reference and no funded loss-absorption path.
2. Keep the SUSD token and vault as source-only/test-only until their economic mode is selected and reviewed. A deployed token with no minting enabled is safer than an unbacked dollar promise.
3. If the project insists on starting with SOBY only and zero external liquidity, choose explicitly between:
   - **Floating collateral-credit mode:** SUSD is not represented as a guaranteed dollar. Its market value floats, and any collateral redemption is in-kind and subject to available collateral and disclosed haircut/queue rules. This avoids a false dollar claim but is not a stablecoin.
   - **Dollar-target mode:** no public minting until an enforceable redemption asset/source, independently verifiable SUSD/USD price, and funded loss-absorption mechanism exist. SOBY may be collateral, but cannot be the sole source of guaranteed dollars.
4. Never treat projected service fees, future demand, a governance-set $1 constant, the SOBY/SUSD pool itself, or unissued protocol tokens as reserves.

## Required insolvency behavior before any borrowing activation

The implementation now distinguishes:
- **Recoverable liquidation:** a liquidator pays SUSD and receives only the WSOBY amount calculated for the debt actually repaid, subject to the position's available collateral and rounding guards.
- **Exhausted or unliquidatable dust:** when collateral reaches zero, or only dust unable to support 1 wei of SUSD repayment remains, the residual debt is recorded as an explicit deficit, new borrowing is frozen globally, and an auditable event is emitted. Dust remains escrowed and is not transferred without payment.
- **System recovery:** repayment with SUSD actually received and burned reduces the recorded deficit; borrowing resumes only when the global recorded deficit reaches zero. No automatic SOBY minting and no forced market sale of user collateral.

This accounting contains damage and makes insolvency visible; it does NOT make the deficit disappear or guarantee SUSD's dollar price. A liquidation incentive cannot solve a market with no bidders or no SUSD liquidity. Any Stability Pool, auction, or backstop must be funded by real participants and must disclose that they can lose value.

## Engineering gate

The current branch adds Foundry regression coverage for partial liquidation capped at available collateral, full collateral exhaustion, residual bad-debt accounting, global borrowing freeze, recovery only after actual SUSD repayment, third-party `repayFor`, repeated partial liquidations, and a fuzzed range of liquidation prices/requested debt amounts to check that collateral is never over-transferred. It also tests two simultaneously insolvent accounts: partial repayment of one account must not unfreeze borrowing, clearing one account must not erase the other account's deficit, and borrowing resumes only after both deficits are actually repaid. These tests are not proof of economic solvency or production safety. Still required before activation: broader invariant/stateful tests across long sequences of deposits, repayments, withdrawals, and liquidations; extreme rounding and near-zero collateral values; oracle outage/depeg/recovery; and debt-cap boundaries; then independent security review.

### Open liquidation and oracle review questions

- The liquidation path uses a market TWAP denominated in SUSD and remains exposed to TWAP manipulation, shallow liquidity, market gaps, and absence of liquidators/SUSD. Reserve-depth thresholds and TWAP windows must be calibrated against actual deployed liquidity; tests alone do not establish this.
- Dust policy: if the whole position cannot support even one wei of SUSD repayment, liquidation reverts and transfers nothing. If a successful partial liquidation leaves residual dust that cannot support one wei, only the paid-for collateral is transferred; the dust remains escrowed, residual debt is recorded as bad debt, and global borrowing freezes. The user or a third party may repay SUSD; a later valid market-price recovery may also make the dust liquidatable. This avoids unpaid collateral transfers and silent debt write-offs.

## Deployment status

Source-only and review-only. No contract has been deployed, no live SUSD has been minted, and no DEX configuration has been changed. This branch must pass the full Foundry suite, receive independent security review, and be merged/deployed only through a separately approved process.
