# SUSD independent USD reference and activation policy

## Purpose

SUSD targets a one-dollar unit of account. A target is not proof of market value, redemption, or solvency. The SOBY/SUSD DEX pair reports only SUSD per SOBY. It cannot prove SUSD/USD by itself.

The project's explicit source and loss-allocation decision is documented in [SUSD_PRICE_AND_LOSS_POLICY.md](./SUSD_PRICE_AND_LOSS_POLICY.md). That decision does not require a paid audit or paid oracle service.

## Required valuation path

The vault accepts a single adapter implementing:

`collateralUsdPriceWad() -> (priceWad, valid)`

The adapter may calculate a collateral USD value only when BOTH inputs are independently justified:

1. A valid, sufficiently deep, time-weighted SOBY/SUSD market observation from the canonical SOBYA V2 pair.
2. An independent SUSD/USD reference that does not derive its value from that same SOBY/SUSD pool.

Acceptable future reference designs require evidence, not assumptions:
- A legally and operationally enforceable redemption facility backed by assets actually available for redemption; or
- A genuinely independent, sufficiently liquid SUSD/USD market with robust TWAP and manipulation controls; or
- Another independently verifiable source with documented trust, liquidity, freshness, and failure assumptions.

A governance-set constant of 1e18, the SUSD token's name, an intended peg, or the SOBY/SUSD pair itself is NOT an independent USD reference.

## Fail-closed rules

- If either input is missing, stale, divergent, too thin, or invalid, the adapter returns `valid=false`.
- The vault then blocks new borrowing and collateral withdrawals that require repricing.
- Repayment remains enabled.
- Liquidation uses a separate direct SOBY/SUSD TWAP, expressed in SUSD per WSOBY, and requires the configured minimum TWAP duration and reserve-depth checks. It does not use or assume SUSD/USD equals $1.
- If the entire position value rounds to zero or cannot support at least 1 wei of SUSD repayment, liquidation reverts without transferring collateral. If a paid partial liquidation leaves residual dust that cannot support 1 wei, that dust remains escrowed (never swept for free), the remaining debt is recorded as a deficit, and global borrowing freezes. Debt can still be repaid during oracle outages.
- A borrow pause must not disable valid-price liquidations.
- Do not silently substitute a last trade, spot reserve ratio, admin-entered price, or assumed $1 value.
- A valid liquidation TWAP is not a USD peg or redemption guarantee; if SUSD is depegged, liquidation clears SUSD-denominated debt at the observed SOBY/SUSD market ratio. A SUSD/USD depeg or deviation-band rejection alone does not disable this path; invalid/stale/thin SOBY/SUSD TWAP still does.
- No collateral is sold automatically to defend the SUSD target.

## Initial risk parameters (test configuration only)

- Maximum LTV: 10% (1,000 bps).
- Liquidation collateral ratio: 300% (30,000 bps).
- Liquidator incentive: at most 5% (500 bps).
- Global debt cap: deployment-configured, nonzero, and intentionally small.
- Collateral: 18-decimal WSOBY only.

These values are conservative starting points for testing, not validated production parameters. They do not eliminate oracle, liquidity, liquidation, governance, or market-gap risk.

## Current implementation limits

- A production SUSD/USD reference adapter is not yet deployed.
- No redemption reserve or enforceable dollar redemption promise is established.
- No funded bad-debt backstop is established. The current contract records deficits and freezes borrowing; repayment reduces recorded deficits. This is accounting and containment, not loss funding.
- Formal verification and further independent review may improve assurance, but a paid independent audit is not a prerequisite for continuing development and internal testing.

## Activation rule

Until a qualifying independent SUSD/USD source is actually deployed and verified, do not configure a production vault or enable real SUSD borrowing. This is an economic/oracle integrity gate, not an audit-budget gate. Development, tests, and documentation continue without a paid auditor.
