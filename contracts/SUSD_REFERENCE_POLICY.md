# SUSD reserve reference and relative-market valuation policy

## Selected protocol convention

SUSD is SOBYA's dollar-denominated stable unit with a **1:1 reference value**. SOBYA's published reserve disclosure records **USD 70,000 in cash custody** under certificate **SH-2026-SOBYA-051**, designated to support **70,000 SUSD**. The certificate summary, custodian details and verification route are available on the [official reserve page](https://snforem-cpu.github.io/sobya-chain/reserve/).

This off-chain custody reserve is distinct from the on-chain WSOBY collateral held by the SUSD vault and from the WSOBY/SUSD DEX pool. The protocol's vault accounting and market valuation remain governed by the contracts described below. The 1:1 figure is the published reference value; it does not create an individual cash-redemption right for every holder or guarantee the secondary-market price.

The SOBY/SUSD pool is used to discover SOBY's market value in SUSD. Its TWAP is not an external SUSD/USD price feed and must not be interpreted as one.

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

The pool ratio derives SOBY's relative market quote in SUSD. SUSD's published 1:1 reference value and cash-custody reserve are documented separately; the pair TWAP is a market-rate source for SOBY/SUSD, not a custody-reserve attestation or an independent SUSD/USD price source.

## Risk and activation

The configured 10% LTV, 300% liquidation ratio, 5% bonus, debt cap, and reserve thresholds are protocol risk controls. Their ongoing effectiveness should be assessed against live pool depth, TWAP manipulation resistance, liquidator SUSD availability and operational monitoring.

SOBYA separately publishes the cash-custody reserve disclosure described above. That reserve statement is an off-chain custody arrangement; it is not an input to the SOBY/SUSD TWAP oracle, does not replace the vault's on-chain WSOBY collateral, and does not promise individual cash redemption. Keep the reserve disclosure, contract collateral accounting and DEX pool liquidity clearly distinguished.
