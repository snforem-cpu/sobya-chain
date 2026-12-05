# SOBYA USD (SUSD) — collateralized stable-unit architecture

## Economic roles

- SOBY remains the native economic asset and required payment asset for SOBYA services.
- SUSD is a non-rebasing 18-decimal stable-unit token with a published 1:1 dollar reference, a disclosed off-chain cash-custody reserve, and an on-chain WSOBY-collateralized credit model. SOBYA's reserve disclosure states USD 70,000 in custody under certificate SH-2026-SOBYA-051 in support of 70,000 SUSD; see https://snforem-cpu.github.io/sobya-chain/reserve/.
- WSOBY is the vault collateral.
- The current vault values WSOBY in SUSD using the SOBY/SUSD TWAP and compares that value with SUSD-denominated debt.
- The SOBY/SUSD oracle measures SOBY's market value in SUSD. SUSD issuance and outstanding debt are managed through on-chain collateral controls, borrowing limits, repayment and liquidation. The disclosed cash-custody reserve is a separate off-chain reserve arrangement; it is not counted as WSOBY vault collateral or DEX pool liquidity, and the pair TWAP is not an independent SUSD/USD price feed.

## Files included in this PR

- `SUSD.sol`: ERC-20-compatible token with one-time vault binding; only the configured vault can mint or burn.
- `SOBYMarketOracle.sol`: reads the SOBYA V2 TWAP for the configured SOBY/SUSD pair, checks minimum reserves on both sides, and reports SUSD per SOBY normalized to 18 decimals.
- `SOBYCompositeValuation.sol`: validates the SOBY/SUSD TWAP duration and exposes it as the relative collateral and liquidation price. It no longer requires an external SUSD/USD reference.
- `SOBYVault.sol`: implements WSOBY collateral accounting, one-time capped bootstrap issuance for initial pool inventory, capped TWAP-gated borrowing, repayment, collateral withdrawal, and SUSD-funded liquidation. Liquidation transfers WSOBY to the liquidator; it does not execute a market sale.

## Critical boundary

The refactor removes the independent SUSD/USD feed from vault LTV accounting. Both collateral value and debt are expressed in SUSD units, so the vault can enforce a relative collateral ratio without converting either side into dollars.

The SOBY/SUSD TWAP establishes the relative market value of SOBY in SUSD; it is not used as a circular measure of SUSD against the external dollar market. The adapter requires a sufficiently deep two-sided pool and a valid observation. If reserves fall below policy thresholds, the observation is stale, or the market data is invalid, borrowing and debt-backed withdrawals fail closed. Repayment remains available, while liquidation requires a valid TWAP and a liquidator with SUSD.

A one-time admin-only bootstrap can issue a debt-accounted SUSD amount against escrowed WSOBY before the pool exists. Its immutable `bootstrapDebtCap` is configured separately from, and must not exceed, the immutable `globalDebtCap`; there is no automatic 1%-of-global-cap rule in the current contract. The bootstrap also requires at least 100 WSOBY units per SUSD unit. Under the proposed initial pool of 700,000 SOBY and 70,000 SUSD, 7,000,000 WSOBY against 70,000 SUSD gives a 1,000% initial collateral ratio, exactly at the configured 10% maximum-LTV boundary and above the 300% liquidation threshold. The former 10:1 floor would yield only 100% at that pool ratio and could make the bootstrap position immediately liquidatable.. This token-unit ratio is not a valuation or peg. The bootstrap collateral remains locked against debt-backed withdrawal until a valid market TWAP exists.

A functioning two-sided pool is essential to produce a reliable SOBY/SUSD market reference. The protocol's $1 denomination defines SUSD accounting; the live pool price is determined by trading activity and available depth. Keep the protocol denomination, the pair's market rate, and any external SUSD/USD market reference clearly distinguished.

## Insolvency containment

The vault caps liquidation to the collateral actually held and to the amount of SUSD actually paid. Residual debt is recorded per account and globally. New borrowing freezes while bad debt remains. Repayment with SUSD actually received reduces the deficit. This exposes and contains losses; it does not fund them or guarantee recovery.

## Current status

SUSD and the WSOBY/SUSD market pair are deployed on SOBYA Mainnet. The pair is funded and DEX swaps have been executed in both directions. The public deployment configuration is maintained in `dex/config.json`. This document records the collateral-credit architecture and its risk controls; use live on-chain contract state when checking the current vault configuration and operational parameters.

## Deployment workflow (scripts are release-locked)

- `script/DeploySUSD.s.sol` reuses the already-published mainnet WSOBY, Factory, TWAP Oracle, and Router; validates their on-chain constructor links; then deploys SUSD, creates or reuses the WSOBY/SUSD pair in the existing Factory, deploys the market oracle, valuation adapter, and vault, and configures the SUSD vault exactly once at the end. It must not deploy replacement DEX infrastructure.
- The deploy script deliberately leaves `DEPLOYMENT_APPROVED = false`. It requires `SUSD_WSOBY_ADDRESS`, `SUSD_FACTORY_ADDRESS`, `SUSD_TWAP_ORACLE_ADDRESS`, `SUSD_ROUTER_ADDRESS`, `SUSD_GLOBAL_DEBT_CAP`, `SUSD_BOOTSTRAP_DEBT_CAP`, `SUSD_MIN_WSOBY_RESERVE`, and `SUSD_MIN_SUSD_RESERVE` from the local Foundry environment. The bootstrap debt cap is a separate immutable constructor parameter and must be greater than zero and no greater than the global debt cap. The four contract addresses must match the verified SOBYA mainnet deployment. Reserve thresholds are raw 18-decimal token units and must be selected from a reviewed liquidity plan. The script checks that Oracle.factory, Router.factory, and Router.wrappedSoby match before broadcasting.
- `script/BootstrapSUSD.s.sol` is a separate operator action. It wraps native SOBY into WSOBY, approves the vault, and invokes the one-time bootstrap for a chosen recipient. It requires `WSOBY_ADDRESS`, `SUSD_VAULT_ADDRESS`, `SUSD_ADMIN_ADDRESS`, `SUSD_BOOTSTRAP_RECIPIENT`, `SUSD_BOOTSTRAP_WSOBY_AMOUNT`, and `SUSD_BOOTSTRAP_MINT_AMOUNT`. The Foundry broadcast signer is explicitly set to the configured admin address. Preflight checks verify that the supplied WSOBY is the vault's actual collateral token, has 18 decimals, the admin matches, no debt already exists, and the 100:1 minimum raw-unit collateral ratio is met. The recipient receives SUSD while the corresponding WSOBY is escrowed as collateral; a separate amount of WSOBY/native SOBY is still required to seed the SOBY/SUSD pool. A working launch proposal is 7,000,000 WSOBY locked against 70,000 SUSD bootstrap debt, with 700,000 WSOBY and 70,000 SUSD seeded into the pool. The remaining 300,000 SOBY from the 1,000,000 SOBY liquidity allocation stays uncommitted as a liquidity reserve. The 100,000 SUSD bootstrap cap remains a ceiling, not an instruction to mint the full amount. Bootstrap collateral cannot simultaneously serve as pool liquidity.

- Foundry broadcasts each deployment operation as a separate transaction. Save every transaction hash and receipt. If a run stops after any successful transaction, do not rerun the script blindly: first reconcile all deployed addresses and the SUSD vault-binding state on-chain. A retry that creates a fresh SUSD token can leave orphaned contracts or create an unintended second pair.

- Neither script adds liquidity, opens public borrowing, or changes the DEX frontend lock. Do not enable either release path until contract review, exact addresses, reserve thresholds, and a separate operational approval are complete.

## Selected conservative launch configuration (engineering decision)

The following values are the selected initial configuration for the proposed first pool. They are deployment inputs, not values silently applied by this source tree; the deployment release gate remains locked.

| Parameter | Selected value | Rationale |
|---|---:|---|
| Global debt cap | 100,000 SUSD | Hard system-wide ceiling; immutable at deployment. |
| Bootstrap debt cap | 100,000 SUSD | Separate one-time ceiling, equal to but never above the global cap. |
| Initial bootstrap issuance | 70,000 SUSD | Initial inventory only; do not mint the full cap. |
| Bootstrap collateral | 7,000,000 WSOBY | At the proposed initial pool ratio, starts at 1,000% collateralization and 10% LTV. |
| Initial pool seed | 700,000 WSOBY + 70,000 SUSD | Initial proposed two-sided market inventory; separate from escrowed collateral. |
| Uncommitted SOBY liquidity reserve | 300,000 SOBY | Held outside the initial pool; not counted as active depth. |
| Oracle minimum WSOBY reserve | 350,000 WSOBY | 50% of the proposed initial WSOBY-side seed; below this the TWAP consumer fails closed. |
| Oracle minimum SUSD reserve | 35,000 SUSD | 50% of the proposed initial SUSD-side seed; below this the TWAP consumer fails closed. |
| Maximum LTV / liquidation ratio / bonus | 10% / 300% / 5% | Conservative initial risk parameters already wired into the deployment script. |

All token quantities above assume 18 decimals. The reserve thresholds are minimum raw reserves on each side, not a guarantee against manipulation. The 30-minute to 2-hour TWAP remains mandatory. A reserve withdrawal or market movement that invalidates the TWAP or drops either reserve below its threshold must stop new borrowing and debt-backed withdrawals. Reassess the thresholds against observed depth and volume before any later expansion; do not lower them merely to keep borrowing open.

At the proposed initial ratio of 0.1 SUSD per SOBY, 7,000,000 WSOBY is valued at 700,000 SUSD and 70,000 SUSD debt is 10% LTV / 1,000% collateralization. This is a relative pool ratio, not a USD valuation or peg. The 100,000 SUSD global cap leaves at most 30,000 SUSD of theoretical headroom after bootstrap, but the vault's 10% LTV still independently limits borrowing; no additional debt is automatically available without sufficient collateral value.

The deployment environment must therefore be populated with these exact initial values: `SUSD_GLOBAL_DEBT_CAP=100000000000000000000000`, `SUSD_BOOTSTRAP_DEBT_CAP=100000000000000000000000`, `SUSD_MIN_WSOBY_RESERVE=350000000000000000000000`, and `SUSD_MIN_SUSD_RESERVE=35000000000000000000000`. The bootstrap script's initial amounts are `7000000000000000000000000` WSOBY and `70000000000000000000000` SUSD. These are plain base-10 integer strings for `envUint` (not scientific notation). Verify actual available balances and the final pair state before broadcasting. No deployment, mint, pool seed, or mainnet transaction is authorized by documenting these values.
