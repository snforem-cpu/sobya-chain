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
- `SOBYVault.sol`: implements WSOBY collateral accounting, capped SUSD borrowing, repayment, collateral withdrawal, and SUSD-funded liquidation. Liquidation transfers WSOBY to the liquidator; it does not execute a market sale.
- Tests cover SUSD authorization/accounting, basic vault flows and fail-closed behavior, and SOBY/SUSD oracle reserve/decimal guards.

## Critical valuation boundary

The SOBY/SUSD pair is circular as a USD reference. It can report SUSD per SOBY, but cannot independently establish SUSD/USD.

The vault accepts an immutable `ISOBYUSDValuation` adapter and only allows borrowing or debt-backed withdrawals when that adapter returns a valid, nonzero price. This interface is not itself an oracle and does not authenticate the truth of a price. A malicious, misconfigured, stale, thin, or circular adapter can make the vault unsafe even though the vault checks its `valid` flag.

**No production-approved valuation adapter is included in this PR.** Do not deploy a vault for public borrowing or configure the SUSD token to it until the valuation source is independently specified, reviewed, and tested against manipulation, staleness, outages, and market divergence. A future design must establish SUSD/USD independently or explicitly define a different debt denomination and risk model; it must not assume SUSD equals $1 merely because its name says USD.

## Current code versus production readiness

The vault source includes a borrowing entrypoint and a liquidation path, but their presence is not approval to enable them in production. No production vault, valuation adapter, SUSD token, or SUSD liquidity pool is deployed by this PR. No live DEX configuration is changed.

Before public borrowing, the next review must resolve at least:

1. Independent and manipulation-resistant collateral valuation, including the actual USD value of SUSD debt.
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

## Deployment sequence constraint

SUSD's vault binding is one-time and irreversible. The intended deployment sequence must therefore be simulated and reviewed carefully: deploy the SUSD token, deploy the final vault with its immutable dependencies and parameters, then configure that exact vault once. Any mistake in the configured vault can permanently strand the mint/burn authority. Never configure it to a test, placeholder, or unreviewed contract.

## Deployment status

Source-only and review-only. No contract has been deployed, no live SUSD has been minted, and no DEX configuration has been changed. This branch must pass the full Foundry suite, receive independent security review, and be merged/deployed only through a separately approved process.
