# SUSD reserve reference and relative-market valuation policy

## Selected protocol convention

SUSD is SOBYA's dollar-denominated stable unit with a **1:1 reference value**. SOBYA's published reserve disclosure records **USD 70,000 in cash custody** under certificate **SH-2026-SOBYA-051**, designated to support **70,000 SUSD**. The certificate summary, custodian details and verification route are available on the [official reserve page](https://snforem-cpu.github.io/sobya-chain/reserve/).

The USD 70,000 cash reserve is held by SafeHaven under custody certificate SH-2026-SOBYA-051 and is designated to support 70,000 SUSD at the published 1:1 reference value. It forms the reserve foundation of SUSD. Separately, the on-chain WSOBY collateral and the WSOBY/SUSD DEX pool provide their own protocol and market functions. SUSD operates within the SOBYA ecosystem; reserve custody is managed institutionally by the named custodian.

The SOBY/SUSD pool provides the live market exchange rate between SOBY and SUSD. The published cash reserve is documented on the official reserve page and is the monetary backing arrangement for SUSD.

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

The pool ratio derives the live SOBY/SUSD market quote. SUSD's 1:1 reference value is supported by the published USD 70,000 SafeHaven cash-custody reserve for 70,000 SUSD. The DEX TWAP reports the pair's trading rate, while the reserve certificate documents the cash held in custody.

## Risk and activation

The configured 10% LTV, 300% liquidation ratio, 5% bonus, debt cap, and reserve thresholds are protocol risk controls. Their ongoing effectiveness should be assessed against live pool depth, TWAP manipulation resistance, liquidator SUSD availability and operational monitoring.

SOBYA's published cash-custody reserve is a core part of the SUSD monetary framework. The reserve is held by SafeHaven for SUSD support, while the vault's WSOBY collateral and DEX pool liquidity perform their respective on-chain functions. Holders use SUSD through the SOBYA ecosystem and its supported markets; the custodian's reserve is managed as an institutional reserve rather than as a walk-in cash-redemption service for individual token holders.
