# SUSD stability and collateral-credit mechanism

## 1. Protocol denomination and market pricing

SOBYA defines **1 SUSD as $1 for protocol accounting and debt denomination**. SUSD is non-rebasing. The SOBY/SUSD pool is the internal market used to discover SOBY's changing value in SUSD; no external SOBY/USD feed is required for this relative valuation path.

Examples:
- 10 SOBY per SUSD means 1 SOBY is quoted at 0.10 SUSD.
- 5 SOBY per SUSD means 1 SOBY is quoted at 0.20 SUSD.
- 20 SOBY per SUSD means 1 SOBY is quoted at 0.05 SUSD.

The vault compares WSOBY collateral value and SUSD debt in the same dollar-denominated protocol unit. In addition to these on-chain controls, SOBYA publishes a cash-custody reserve disclosure of USD 70,000 under certificate SH-2026-SOBYA-051, designated to support 70,000 SUSD at a 1:1 reference value. The off-chain custody reserve is distinct from WSOBY collateral escrowed in the vault and from the DEX pool's tradable SUSD inventory. The published reference value does not create an individual cash-redemption right for each holder or guarantee a secondary-market price.

## 2. Issuance, debt, and repayment

1. Only the configured vault can mint or burn SUSD.
2. Borrowers deposit WSOBY and borrow only while the SOBY/SUSD TWAP is valid, LTV and global debt caps are respected, the vault is not paused, and no bad debt is outstanding.
3. Debt-backed withdrawals re-check the current market valuation.
4. Repayment burns SUSD and remains available during oracle outages and pause.
5. No uncollateralized minting, rebasing, or automatic unbacked supply expansion/contraction is used.

## 3. One-time bootstrap and initial pool

The one-time admin-only `bootstrapIssue` path resolves the initial circular dependency (the pool needs SUSD inventory, while the oracle needs a seeded pool):

- It can be used once, before any debt exists, and is capped by the immutable bootstrap debt cap, which cannot exceed the global debt cap.
- It escrows actual WSOBY and books collateral and debt to the selected recipient.
- The contract requires at least **100 WSOBY per 1 SUSD** by raw 18-decimal token units. This is a launch guard, not a market price or USD valuation.
- The selected configuration is 7,000,000 WSOBY collateral against 70,000 SUSD bootstrap debt, with a separate initial pool seed of 700,000 WSOBY + 70,000 SUSD.
- The 7m collateral is not counted as pool liquidity. The 300,000 SOBY reserve remains outside the pool.

The bootstrap does not add liquidity itself. The pool must receive real two-sided liquidity before a usable TWAP exists.

## 4. Oracle, liquidation, and loss containment

The market oracle checks pair token identity, reserve floors, decimals, and the TWAP observation. The valuation adapter accepts observations from 30 minutes through 2 hours. Thin, stale, unavailable, zero, or reverting observations fail closed.

- Borrowing and debt-backed withdrawals stop when valuation is invalid.
- Liquidation uses the validated SOBY/SUSD TWAP and requires a liquidator to transfer actual SUSD.
- Repayment remains available.
- Residual debt is recorded per account and globally; new borrowing freezes while bad debt remains.
- Bad-debt accounting exposes losses but does not fund them or create liquidators.

## 5. Stability behavior and limitations

SUSD uses an algorithmically managed, collateralized-credit model rather than an unbacked expansion/contraction loop. New supply is created only through the vault against WSOBY collateral and within risk limits; repayment burns SUSD and reduces outstanding supply; liquidation enforces collateral discipline. These are the protocol's supply-management mechanisms. Market stability also depends on liquidity, demand, oracle quality and correct operation of the contracts.

The SOBY/SUSD pool determines SOBY's relative market price in SUSD. Its TWAP is a pair-specific market observation, not an independent SUSD/USD feed. SUSD's published cash-custody reserve is documented separately from the on-chain collateral-credit mechanism and the pool's available trading liquidity. Reserve details and the certificate reference are published at https://snforem-cpu.github.io/sobya-chain/reserve/.

## 6. Selected engineering parameters

- Global debt cap: **100,000 SUSD**.
- One-time bootstrap cap: **100,000 SUSD**.
- Initial bootstrap: **70,000 SUSD** against **7,000,000 WSOBY**.
- Initial separate pool seed: **700,000 WSOBY + 70,000 SUSD**.
- Outside-pool SOBY reserve: **300,000 SOBY**.
- Minimum oracle reserves: **350,000 WSOBY and 35,000 SUSD**.
- Maximum LTV: **10%**.
- Liquidation ratio: **300%**.
- Liquidation bonus: **5%**.
- TWAP window: **30 minutes to 2 hours**.

These are the selected engineering parameters, not proof of safe production liquidity or calibrated loss tolerance. The global debt cap limits nominal protocol debt in SUSD; it is not a USD loss guarantee.

## 7. Deployment status

SUSD and its WSOBY/SUSD market pair have since been deployed on SOBYA Mainnet, and DEX swaps have been executed in both directions. The scripts in this repository are retained as deployment and recovery references; do not rerun them against mainnet without first reconciling the live contract addresses, vault binding, bootstrap state, balances and pool reserves.
