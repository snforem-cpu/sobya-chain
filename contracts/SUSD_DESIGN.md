# SOBYA USD (SUSD) — implementation foundation

## Economic roles

- SOBY remains the native economic asset and the required payment asset for SOBYA services.
- SUSD is a separate, non-rebasing 18-decimal token intended to target one US dollar.
- No mechanism in this foundation caps SOBY's market price or automatically sells collateralized SOBY.
- A SOBY/SUSD pool reports only the market ratio **SUSD per SOBY**. It does not prove that SUSD is worth one dollar.

## Included in this first implementation slice

- `SUSD.sol`: ERC-20-compatible token with a one-time vault binding. Only that vault can mint or burn. The deployer cannot replace the configured vault.
- `SOBYMarketOracle.sol`: reads the existing SOBYA V2 TWAP for the canonical SOBY/SUSD pair, checks both reserve sides against configured minimums, and normalizes the ratio to 18 decimals.
- `SUSD.t.sol`: basic authorization, one-time binding, mint/burn accounting, and transfer tests.

## Explicitly not enabled

Borrowing, collateral valuation in USD, liquidations, automatic collateral sales, and any claim of guaranteed USD redemption are deliberately absent from this slice.

The current pair alone is circular as a USD reference: it can report SUSD per SOBY, but cannot establish SUSD/USD. Before enabling borrowing, a separately justified SUSD/USD valuation or redemption mechanism and a tested liquidation path are required. If either reference is stale, unavailable, too thin, or inconsistent, new borrowing must fail closed.

## Economic safety invariants for the next stages

1. No admin mint path; mint/burn authority belongs only to the configured vault.
2. No automatic market sale of user SOBY collateral to defend SUSD.
3. No borrowing against an unverified USD valuation.
4. No borrowing until liquidation execution and bad-debt behavior are tested.
5. Use conservative collateral haircuts, global/per-account debt caps, and upward rounding for debt.
6. Keep SOBY service-fee demand separate from SUSD stabilization accounting; never mint SOBY to cover SUSD losses.
7. Any future stability reserve must consist of actually received assets, not projected service revenue or promises.

## Deployment status

Source-only foundation. No contract has been deployed, no DEX configuration has been changed, and no live SUSD has been minted. This branch must pass Foundry tests, receive independent security review, and be merged/deployed through a separately reviewed process.
