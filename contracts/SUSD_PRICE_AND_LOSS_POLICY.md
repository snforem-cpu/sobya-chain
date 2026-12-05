# SUSD reserve, valuation, and loss-allocation policy

**Status:** Mainnet SUSD market pair deployed and funded; DEX swaps exercised in both directions. This document records the protocol's valuation and loss-control policy.  
**Updated:** 2026-12-03.

## 1. Published reserve reference and market-price methodology

SOBYA defines **1 SUSD as $1 for protocol accounting and debt denomination**. The SOBY/SUSD pool is the internal market used to discover SOBY's changing value in SUSD; the vault does not require an external SOBY/USD feed for this calculation.

The market oracle returns the TWAP amount of SUSD for one SOBY. Thus 10 SOBY per SUSD implies 0.10 SUSD per SOBY; 5 per SUSD implies 0.20; and 20 per SUSD implies 0.05. WSOBY collateral and SUSD debt are compared in the same denomination.

SUSD's published 1:1 reference value is supported by the cash-custody reserve disclosure described in the reserve policy. The SOBY/SUSD ratio measures the relative market value of SOBY in SUSD; the pair TWAP is not an independent external SUSD/USD price feed. The custody reserve, vault collateral valuation and DEX market rate are separate references and should be assessed according to their respective evidence.

## 2. Market bootstrap and oracle behavior

The valuation adapter requires a valid SOBY/SUSD TWAP observed for 30 minutes to 2 hours, and the market oracle enforces minimum reserves on both sides.

If the pool is not seeded with real two-sided liquidity, or is thin, stale, manipulated, or unavailable:
- the oracle returns invalid;
- new borrowing and debt-backed collateral withdrawals fail closed;
- liquidation requiring the market quote is unavailable;
- repayment remains available.

The one-time bootstrap requires at least 100 WSOBY per SUSD by raw 18-decimal token units. This is a launch guard, not a market price or USD peg. The selected 7,000,000 WSOBY / 70,000 SUSD bootstrap position is separate from the 700,000 WSOBY / 70,000 SUSD initial pool seed.

## 3. Risk controls

- Borrowing is limited by the configured LTV and global debt cap.
- New borrowing is blocked while recorded bad debt exists or the vault is paused.
- Debt-backed withdrawals re-check the current relative market valuation.
- Liquidation uses the same SOBY/SUSD TWAP and requires the liquidator to transfer actual SUSD.
- Thin, stale, unavailable, zero, or reverting market observations fail closed.
- The 10% LTV, 300% liquidation ratio, 5% incentive, reserve thresholds, and TWAP windows are engineering parameters, not production-calibrated guarantees.

## 4. Loss allocation

1. Borrowers remain responsible for SUSD debt.
2. A liquidator must actually pay SUSD and receives only the corresponding WSOBY collateral.
3. Unpaid residual debt is recorded per account and globally.
4. New borrowing freezes while global bad debt remains.
5. Actual borrower or third-party SUSD repayments reduce debt and recorded deficits.
6. No unbacked minting, hidden write-off, forced socialization, or fictitious reserve is permitted.

Bad-debt accounting contains and exposes losses; it does not fund them. If no liquidator has SUSD or no market exists, the protocol cannot manufacture either.

## 5. External dollar claim boundary

SUSD has a published 1:1 reference value and a disclosed cash-custody reserve: USD 70,000 is stated in custody certificate SH-2026-SOBYA-051 as designated to support 70,000 SUSD. The [official reserve page](https://snforem-cpu.github.io/sobya-chain/reserve/) publishes the certificate reference, custodian details and stated insurance terms.

This off-chain custody reserve is separate from WSOBY collateral held by the on-chain vault and from SUSD inventory available in the DEX pool. The reserve statement does not create an individual cash-redemption right for every holder or guarantee a secondary-market price. The SUSD/USD market reference, the WSOBY/SUSD pool TWAP, vault collateral accounting and custody reserve are separate concepts and must not be conflated.

## 6. Selected initial configuration

- Global immutable debt cap: **100,000 SUSD**.
- Immutable one-time bootstrap cap: **100,000 SUSD**.
- Initial bootstrap issuance: **70,000 SUSD** against **7,000,000 WSOBY** escrowed.
- Initial separate pool seed: **700,000 WSOBY + 70,000 SUSD**.
- Hold **300,000 SOBY** outside the pool as uncommitted liquidity reserve.
- Oracle minimum reserves: **350,000 WSOBY and 35,000 SUSD**.
- Max LTV **10%**, liquidation ratio **300%**, liquidation bonus **5%**, TWAP window **30 minutes to 2 hours**.

All values use 18-decimal raw units. The 7m collateral is not counted as pool liquidity, and the 300k outside-pool reserve is not counted as either collateral or pool depth. These values do not unlock deployment, create liquidity, mint tokens, or authorize a mainnet transaction.
