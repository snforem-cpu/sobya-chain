# SOBYA USD (SUSD) — relative collateral-credit foundation

## Economic roles

- SOBY remains the native economic asset and required payment asset for SOBYA services.
- SUSD is a separate, non-rebasing 18-decimal debt token intended for use within SOBYA and designed with a soft dollar aspiration, not a guaranteed peg.
- WSOBY is the vault collateral.
- The current vault values WSOBY in SUSD using the SOBY/SUSD TWAP and compares that value with SUSD-denominated debt.
- The SOBY/SUSD ratio is not a SUSD/USD reference. No cash reserve, dollar redemption promise, or guaranteed $1 floor is established.

## Files included in this PR

- `SUSD.sol`: ERC-20-compatible token with one-time vault binding; only the configured vault can mint or burn.
- `SOBYMarketOracle.sol`: reads the SOBYA V2 TWAP for the configured SOBY/SUSD pair, checks minimum reserves on both sides, and reports SUSD per SOBY normalized to 18 decimals.
- `SOBYCompositeValuation.sol`: validates the SOBY/SUSD TWAP duration and exposes it as the relative collateral and liquidation price. It no longer requires an external SUSD/USD reference.
- `SOBYVault.sol`: implements WSOBY collateral accounting, one-time capped bootstrap issuance for initial pool inventory, capped TWAP-gated borrowing, repayment, collateral withdrawal, and SUSD-funded liquidation. Liquidation transfers WSOBY to the liquidator; it does not execute a market sale.

## Critical boundary

The refactor removes the independent SUSD/USD feed from vault LTV accounting. Both collateral value and debt are expressed in SUSD units, so the vault can enforce a relative collateral ratio without converting either side into dollars.

This does **not** establish the dollar value of SUSD. The current adapter still requires a real, sufficiently deep SOBY/SUSD TWAP. If no two-sided pool exists, or its reserves are too small, the observation is stale, or the market is manipulable, borrowing and debt-backed withdrawals fail closed. Repayment remains available. Liquidation also requires a valid TWAP and a liquidator with actual SUSD.

A one-time admin-only bootstrap can issue a debt-accounted SUSD amount against escrowed WSOBY before the pool exists. Its immutable `bootstrapDebtCap` is configured separately from, and must not exceed, the immutable `globalDebtCap`; there is no automatic 1%-of-global-cap rule in the current contract. The bootstrap also requires at least 100 WSOBY units per SUSD unit. Under the proposed initial pool of 700,000 SOBY and 70,000 SUSD, 7,000,000 WSOBY against 70,000 SUSD gives a 1,000% initial collateral ratio, exactly at the configured 10% maximum-LTV boundary and above the 300% liquidation threshold. The former 10:1 floor would yield only 100% at that pool ratio and could make the bootstrap position immediately liquidatable.. This token-unit ratio is not a valuation or peg. The bootstrap collateral remains locked against debt-backed withdrawal until a valid market TWAP exists.

A zero-liquidity pool cannot produce a reliable market price. This refactor removes one external dependency but does not create the first pool, market depth, SUSD buyers, liquidators, or dollar redemption capacity. A hard-coded $1 or fixed exchange ratio must not be represented as a market price.

## Insolvency containment

The vault caps liquidation to the collateral actually held and to the amount of SUSD actually paid. Residual debt is recorded per account and globally. New borrowing freezes while bad debt remains. Repayment with SUSD actually received reduces the deficit. This exposes and contains losses; it does not fund them or guarantee recovery.

## Current status

Source-only and review-only. No contract has been deployed, no SUSD vault binding has been configured, no live SUSD has been minted, and no live DEX setting has been changed. Risk parameters remain test defaults and must be calibrated against actual market depth before any activation.

## Deployment workflow (scripts are release-locked)

- `script/DeploySUSD.s.sol` reuses the already-published mainnet WSOBY, Factory, TWAP Oracle, and Router; validates their on-chain constructor links; then deploys SUSD, creates or reuses the WSOBY/SUSD pair in the existing Factory, deploys the market oracle, valuation adapter, and vault, and configures the SUSD vault exactly once at the end. It must not deploy replacement DEX infrastructure.
- The deploy script deliberately leaves `DEPLOYMENT_APPROVED = false`. It requires `SUSD_WSOBY_ADDRESS`, `SUSD_FACTORY_ADDRESS`, `SUSD_TWAP_ORACLE_ADDRESS`, `SUSD_ROUTER_ADDRESS`, `SUSD_GLOBAL_DEBT_CAP`, `SUSD_BOOTSTRAP_DEBT_CAP`, `SUSD_MIN_WSOBY_RESERVE`, and `SUSD_MIN_SUSD_RESERVE` from the local Foundry environment. The bootstrap debt cap is a separate immutable constructor parameter and must be greater than zero and no greater than the global debt cap. The four contract addresses must match the verified SOBYA mainnet deployment. Reserve thresholds are raw 18-decimal token units and must be selected from a reviewed liquidity plan. The script checks that Oracle.factory, Router.factory, and Router.wrappedSoby match before broadcasting.
- `script/BootstrapSUSD.s.sol` is a separate operator action. It wraps native SOBY into WSOBY, approves the vault, and invokes the one-time bootstrap for a chosen recipient. It requires `WSOBY_ADDRESS`, `SUSD_VAULT_ADDRESS`, `SUSD_ADMIN_ADDRESS`, `SUSD_BOOTSTRAP_RECIPIENT`, `SUSD_BOOTSTRAP_WSOBY_AMOUNT`, and `SUSD_BOOTSTRAP_MINT_AMOUNT`. The Foundry broadcast signer is explicitly set to the configured admin address. Preflight checks verify that the supplied WSOBY is the vault's actual collateral token, has 18 decimals, the admin matches, no debt already exists, and the 100:1 minimum raw-unit collateral ratio is met. The recipient receives SUSD while the corresponding WSOBY is escrowed as collateral; a separate amount of WSOBY/native SOBY is still required to seed the SOBY/SUSD pool. A working launch proposal is 7,000,000 WSOBY locked against 70,000 SUSD bootstrap debt, with 700,000 WSOBY and 70,000 SUSD seeded into the pool. The remaining 300,000 SOBY from the 1,000,000 SOBY liquidity allocation stays uncommitted as a liquidity reserve. The 100,000 SUSD bootstrap cap remains a ceiling, not an instruction to mint the full amount. Bootstrap collateral cannot simultaneously serve as pool liquidity.

- Foundry broadcasts each deployment operation as a separate transaction. Save every transaction hash and receipt. If a run stops after any successful transaction, do not rerun the script blindly: first reconcile all deployed addresses and the SUSD vault-binding state on-chain. A retry that creates a fresh SUSD token can leave orphaned contracts or create an unintended second pair.

- Neither script adds liquidity, opens public borrowing, or changes the DEX frontend lock. Do not enable either release path until contract review, exact addresses, reserve thresholds, and a separate operational approval are complete.
