# SUSD stability and collateral-credit mechanism

## 1. Selected model

SUSD is a non-rebasing token issued as debt against WSOBY collateral. The vault uses **relative SOBY/SUSD market valuation** rather than requiring an external SUSD/USD feed to calculate collateralization.

This enables development of a SOBY-backed credit system without an initial dollar reserve or paid USD-oracle service. It does not make SUSD a guaranteed dollar stablecoin.

## 2. Issuance and debt accounting

1. Only the configured vault can mint or burn SUSD.
2. A borrower deposits WSOBY and may borrow SUSD only while the SOBY/SUSD market TWAP is valid, the position is within LTV, the global debt cap has room, the vault is not paused, and no bad debt is outstanding.
3. Collateral value and debt are both denominated in SUSD for the LTV comparison.
4. Debt-backed withdrawals re-check the same market valuation.
5. Repayment burns SUSD and remains available during oracle outages and pause.
6. No uncollateralized minting, rebasing, or automatic supply expansion/contraction is used.

## 3. One-time bootstrap before the first pool

The vault includes a restricted `bootstrapIssue` path to break the initial circular dependency (no pool means no TWAP, while no SUSD means no first pool):

- Only the vault admin can call it, exactly once, before any debt exists.
- It escrows real WSOBY from the admin and books both collateral and debt to the named recipient.
- The bootstrap debt is capped by the separately configured immutable `SUSD_BOOTSTRAP_DEBT_CAP`; the vault enforces `0 < bootstrapDebtCap <= globalDebtCap`. It is no longer derived as a percentage of the global debt ceiling.
- It requires at least 10 raw 18-decimal WSOBY units for each SUSD unit issued. This is a token-quantity launch guard only; it is not a valuation, an oracle, a dollar peg, or proof of solvency.
- The issued SUSD can be used as initial pool inventory. The bootstrap collateral cannot be withdrawn against debt until a valid market TWAP exists; thereafter ordinary LTV checks apply. Liquidation likewise still requires a valid TWAP and actual SUSD from a liquidator.
- The bootstrap is not repeatable and cannot be used for public borrowing. The admin must choose the amount and recipient carefully; the initial pool ratio is still a market-launch choice and can be manipulated if liquidity is thin.

This is a deliberately small, one-shot technical bootstrap, not a mechanism that creates external value or guarantees $1.

## 4. Market-based adjustment (not a peg controller)

- If SUSD trades below a user's debt unit, borrowers or third parties may choose to buy SUSD and repay debt, reducing outstanding supply.
- If SUSD trades above its debt unit, additional SUSD can be borrowed only against real WSOBY collateral and within risk limits.
- These incentives are voluntary. They do not guarantee buyers, liquidity, a $1 price, or redemption.

The protocol does not conduct unfunded buybacks or claim that a market ratio is a dollar reference.

## 5. Market oracle and zero-liquidity boundary

The valuation adapter requires a valid SOBY/SUSD TWAP observed for at least 30 minutes and no more than 2 hours. The underlying market oracle checks pair identity and minimum reserves.

**No pool depth means no usable price.** If the pair is unseeded, too thin, stale, manipulated, or unavailable, borrowing and debt-backed withdrawals fail closed. Repayment remains open; liquidation also requires a valid TWAP and an actual SUSD-paying liquidator.

This is an important remaining bootstrap constraint: removing the external USD feed does not manufacture the initial SOBY/SUSD market or its two-sided liquidity. A fixed $1 or hard-coded exchange ratio is not an acceptable substitute for a real market observation.

## 6. Liquidation and loss containment

- Liquidation settles SUSD debt against WSOBY using the validated SOBY/SUSD TWAP.
- The liquidator must transfer actual SUSD and receives only collateral corresponding to the amount repaid.
- Residual debt is recorded per account and globally. While any bad debt remains, new borrowing and collateral withdrawals from every debt-bearing position are frozen; debt-free users may still withdraw their unencumbered collateral.
- Liquidation and actual SUSD repayment remain available. Repayment reduces the recorded deficit; no unrelated user's collateral is seized and no deficit is hidden or erased.
- A regression now forces one position into residual bad debt and verifies that a separate, otherwise healthy debt-bearing position cannot withdraw collateral until the deficit is cleared.
- If there are no liquidators or no SUSD available, the protocol cannot create them.

This is loss containment, not a funded backstop.

## 7. Risk parameters

The existing 10% LTV, 300% liquidation ratio, 5% bonus, global debt cap, reserve-depth thresholds, and TWAP windows are test starting points only. They must not be treated as production-calibrated values. Stress testing must include rapid SOBY declines, thin liquidity, liquidity withdrawal, oracle outage/recovery, partial liquidations, dust, and no-bidder conditions.

## 8. What SUSD does and does not promise

SUSD is intended to be useful as an internal SOBYA credit/payment unit. The current design does not prove or guarantee that one SUSD equals one US dollar, can be redeemed for one dollar, or can always be sold. A genuine dollar peg requires independent dollar price discovery and an enforceable, funded redemption or arbitrage mechanism.

No contract deployment, one-time vault binding, or public borrowing activation is authorized by this design document.

## Deployment workflow (scripts are release-locked)

- `script/DeploySUSD.s.sol` reuses the existing SOBYA Mainnet WSOBY, Factory, TWAP Oracle, and Router. It verifies contract code, WSOBY decimals, Oracle/Factory linkage, and Router/Factory/WSOBY linkage before deploying SUSD, creating or reusing the WSOBY/SUSD pair in the existing Factory, deploying the market oracle, valuation adapter, and vault, then configuring the SUSD vault exactly once at the end. It must not deploy replacement DEX infrastructure.
- The deploy script deliberately leaves `DEPLOYMENT_APPROVED = false`. It requires `SUSD_WSOBY_ADDRESS`, `SUSD_FACTORY_ADDRESS`, `SUSD_TWAP_ORACLE_ADDRESS`, `SUSD_ROUTER_ADDRESS`, `SUSD_GLOBAL_DEBT_CAP`, `SUSD_BOOTSTRAP_DEBT_CAP`, `SUSD_MIN_WSOBY_RESERVE`, and `SUSD_MIN_SUSD_RESERVE` from the local Foundry environment. Reserve thresholds are raw 18-decimal token units and must be selected from a reviewed liquidity plan.
- `script/BootstrapSUSD.s.sol` is a separate operator action. It wraps native SOBY into WSOBY, approves the vault, and invokes the one-time bootstrap for a chosen recipient. It requires `WSOBY_ADDRESS`, `SUSD_VAULT_ADDRESS`, `SUSD_ADMIN_ADDRESS`, `SUSD_BOOTSTRAP_RECIPIENT`, `SUSD_BOOTSTRAP_WSOBY_AMOUNT`, and `SUSD_BOOTSTRAP_MINT_AMOUNT`. The Foundry broadcast signer is explicitly set to the configured admin address.
- Neither script adds liquidity, opens public borrowing, or changes the DEX frontend lock. Do not enable either release path until contract review, exact addresses, reserve thresholds, and a separate operational approval are complete.

## 9. Approved phase-one SOBY allocation (planning baseline; not a transfer)

The phase-one planning budget is **10,000,000 SOBY**, subject to the owner confirming that these tokens are actually available and can be segregated from existing obligations. This is an allocation plan only; it does not authorize a transfer, mint, deployment, liquidity addition, or activation.

| Bucket | SOBY | Handling |
|---|---:|---|
| Vault collateral budget | 7,000,000 | Segregated for vault backing. The proposed bootstrap position uses 1,000,000 WSOBY from this bucket; the remaining 6,000,000 is not automatically deposited or made available for borrowing. |
| Initial DEX liquidity | 1,000,000 | Separate WSOBY/SOBY-side pool inventory. It must not be counted as vault collateral. |
| Safety reserve | 1,000,000 | Kept outside the vault and LP; unavailable for routine issuance or liquidity operations. |
| Expansion reserve | 1,000,000 | Untouched until a later risk review and separate approval. |
| **Total** | **10,000,000** | No bucket may be double-counted. |

The proposed technical bootstrap target is **up to 100,000 SUSD**, backed by **1,000,000 WSOBY** in a one-time vault position under the existing 10:1 raw-unit bootstrap constraint. This is not a $1 valuation, redemption promise, or evidence that the market can absorb that amount.

**Bootstrap cap is now independent:** the vault constructor accepts `bootstrapDebtCap` as a separate immutable value and enforces `0 < bootstrapDebtCap <= globalDebtCap`. A 100,000 SUSD bootstrap therefore does not mechanically require a 10,000,000 SUSD global debt ceiling. This separation is a configuration improvement, not evidence that either amount is safe; the bootstrap amount must still be bounded by demonstrated market depth and an approved loss budget.

The separate 1,000,000 SOBY/WSOBY pool allocation plus bootstrap SUSD inventory is only a proposed seed ratio. It does not establish a fair price or USD peg. Minimum reserve thresholds, price impact, TWAP manipulation cost, LP ownership/withdrawal controls, and liquidator sourcing must be evaluated before any seed transaction. Public borrowing and swaps remain locked until those checks pass.

## 10. Initial-pool depth review and TWAP manipulation boundary

The proposed seed of 1,000,000 SOBY and 100,000 SUSD establishes an initial pool ratio only. It is not a fair-value input, not a USD price, and not evidence of safe borrowing capacity.

A constant-product spot-impact regression was added for the proposed seed using the existing router's 0.30% fee model. In that simplified model:
- A 2,500 SUSD one-sided swap (2.5% of the SUSD reserve) moves the immediate SUSD-per-SOBY spot ratio by at least 5%.
- A 1,000 SUSD swap (1% of the SUSD reserve) moves the immediate spot ratio by more than 2%.

These are deterministic spot-price calculations, **not** a full TWAP manipulation-cost simulation. They omit block-by-block observation timing, arbitrage competition, gas, external venues, LP withdrawals, and attacker financing. They nevertheless show that the proposed seed is thin relative to even modest SUSD-side trades.

The 30-minute minimum TWAP does not by itself make this pool manipulation-resistant: the permissionless oracle records cumulative pool prices, while the consumer checks only the TWAP age and configured raw reserve floors. A sustained distorted pool price can still influence the TWAP. Reserve floors are necessary circuit breakers, not a security proof.

**Phase-one activation rule:** do not enable borrowing based only on the proposed 1,000,000 / 100,000 seed or one successful 30-minute observation. Before activation, require a separate, reproducible fork/stress test that:
1. simulates a same-block spot move and sustained manipulation across the full observation window;
2. tests the smallest attacker trade that breaches the vault's borrowing/LTV decision threshold, with and without arbitrage;
3. tests LP withdrawal, reserve-floor crossing, stale observations, and observation rollover;
4. records price deviation, attacker capital temporarily required, fees, and recovery time; and
5. demonstrates that the configured reserve floors and global debt cap keep worst-case bad debt within a separately approved loss budget.

Do not invent a minimum reserve amount from the 10M SOBY allocation alone. Set `SUSD_MIN_WSOBY_RESERVE` and `SUSD_MIN_SUSD_RESERVE` only after the actual token decimals, initial pair balances, and the above stress results are reviewed.

## 11. Debt ceiling and bootstrap cap are not interchangeable

The previous vault implementation derived `bootstrapDebtCap = globalDebtCap / 100`, coupling a 100,000 SUSD bootstrap to a 10,000,000 SUSD global debt ceiling. This has been removed: the vault now accepts a separate immutable bootstrap cap and enforces `0 < bootstrapDebtCap <= globalDebtCap`. The deployer must set `SUSD_BOOTSTRAP_DEBT_CAP` explicitly. This decoupling does not itself establish a safe global debt ceiling; that ceiling must still be calibrated against demonstrated market depth and loss tolerance.

**Do not set the global debt cap to 10,000,000 SUSD merely to permit the 100,000 SUSD bootstrap.** The code now separates the one-time bootstrap cap as an explicit constructor/deployment parameter with invariant `0 < bootstrapDebtCap <= globalDebtCap`. The new constructor and deployment wiring require dedicated CI validation. The global debt ceiling remains unset for production until calibrated from demonstrated market depth and loss tolerance. The 100,000 SUSD bootstrap target is still not approved for execution.

## 12. TWAP and liquidity-withdrawal stress regressions

The Foundry suite now exercises the actual `SobyaV2Pair`, `SobyaV2Oracle`, and `SOBYMarketOracle` contracts together:

- A reserve-ratio change is applied after the first 15 minutes of a 30-minute observation window. The resulting TWAP moves materially toward the manipulated spot ratio, demonstrating that a sustained reserve distortion contributes to the average; the 30-minute minimum alone is not a manipulation defense.
- The test removes the pool's available LP position through the pair's real `transfer` + `burn` path. The market oracle rejects valuation while reserves are below the configured floors.
- After both sides are re-seeded, the test rolls the oracle checkpoint and requires a fresh 30-minute observation interval before valuation is accepted again.
- Existing regressions continue to cover stale observations, minimum-window enforcement, cumulative-price behavior, timestamp wrap, and historical TWAP readability after reserves reach zero.

The current regression run passed **114 Foundry tests, 0 failed, 0 skipped**. These tests establish contract behavior for the modeled scenarios only. They do **not** quantify the cheapest attacker capital, simulate a competitive arbitrageur, prove safety under repeated block-by-block manipulation, establish a safe reserve floor, or prove that SUSD is worth USD 1.

A further bounded regression, `testMultiIntervalManipulationAndReverseArbitrageAreReflectedInTwap`, now performs two real pair swaps over three 10-minute accrual intervals: a token0-in reserve shock, followed by a reverse token1-in flow representing partial arbitrage recovery. It asserts that the 30-minute TWAP remains below parity while recovering above the first distorted spot ratio. This confirms that the oracle averages the time spent at each reserve state; it does not model a rational arbitrageur's profit, external markets, gas, attacker financing, or an optimal manipulation strategy.

**Still required before activation:** a fork-based economic campaign with adversarial trades across multiple blocks, realistic arbitrage sizing and incentives enabled and disabled, repeated LP withdrawals/re-additions, observation rollover, price-recovery timing, and a quantified maximum bad-debt/loss budget. The current deterministic reverse swap is a regression fixture, not a competitive-arbitrage simulation. No production reserve thresholds or borrowing cap should be approved until that campaign is reviewed.


## 13. Vault market-markdown stress regression

`SOBYVaultMarketStress.t.sol` connects the market valuation returned by the valuation adapter to the vault's actual risk decisions:

- Opens a position with 100 WSOBY collateral and 20 SUSD debt at 2 SUSD/WSOBY (10% LTV).
- Moves the supplied market valuation to 0.60 SUSD/WSOBY, exactly the 300% liquidation boundary, and verifies liquidation is rejected because the contract uses a strict-below comparison.
- Moves valuation to 0.59 SUSD/WSOBY (29,500 bps collateral ratio), verifies additional borrowing is rejected, and verifies a real partial liquidation reduces both debt and collateral while preserving aggregate debt accounting.
- Separately makes the valuation unavailable and verifies borrowing and liquidation fail closed while repayment remains available.

**Scope limitation:** this is a vault integration regression with a deterministic valuation adapter. It proves how the vault reacts when a validated market price changes; it does not prove that a live TWAP will move by these amounts, estimate manipulation capital, model competing arbitrageurs, or establish a safe production LTV/liquidation ratio. Those require fork-based, multi-actor market simulations and measured pool depth. No production risk parameter is approved by this test.


## 13. Vault decisions wired to the live TWAP path (bounded integration tests)

`SOBYMarketVaultIntegration.t.sol` now exercises the actual in-repository V2 pair, cumulative-price oracle, market adapter, composite valuation, and vault together rather than replacing the valuation with a programmable mock:

- A 1,000 WSOBY / 2,000 SUSD test pool is observed for the full 30-minute minimum window. The initial market valuation is checked near 2 SUSD per WSOBY, and a 100 WSOBY collateral position can borrow 20 SUSD at the configured 10% LTV.
- A real pair swap then changes reserves. After the next observation window, the market TWAP is consumed by the vault and an additional borrow is rejected without changing debt or minting SUSD.
- A separate sequence opens the same 20 SUSD debt, moves the pool price down, waits for the oracle window, confirms the position crosses the configured 300% liquidation threshold, and executes a partial liquidation against the TWAP-derived valuation. Debt and collateral balances are asserted after settlement.

The tests passed as part of the 119-test Foundry run on the current PR head. These are deterministic local simulations using test tokens and a shallow synthetic pool. They do **not** estimate the attacker's net cost after arbitrage, prove manipulation resistance on a live market, model external venues or MEV, or establish a safe production LTV/debt cap. A fork-based multi-block adversarial campaign with measured capital, arbitrage response, liquidity-provider behavior, and explicit loss-budget assertions remains a release blocker.

The bootstrap-cap source comment was also corrected: the immutable bootstrap cap is independently configured and bounded by the global debt ceiling; it is no longer described as 1% of that ceiling.


## 14. Adversarial multi-interval campaign (synthetic-pool regression)

`SOBYMarketAdversarialCampaign.t.sol` adds two end-to-end adversarial sequences against the real local V2 pair, cumulative TWAP oracle, market adapter, composite valuation, and vault:

- `testThirtyAndSixtyMinuteAttackThenArbitrageRecovery` measures the attacker's 5,000 WSOBY gross input, SUSD received from the reserve shock, a reverse-flow arbitrage trade spending one third of that SUSD, WSOBY bought back, and remaining net WSOBY exposure. It samples the valuation after the 30-minute and 60-minute stages and checks that the market TWAP records the sustained distortion rather than instantly reverting to parity.
- `testSustainedReserveCollapseCanCreateBadDebtAndFreezeBorrowing` opens a 20 SUSD debt against 100 WSOBY, sells 20,000 WSOBY into the 1,000/2,000 synthetic pool, waits for a full post-shock 30-minute TWAP interval, then liquidates only up to the collateral-supported amount. It asserts that residual debt is recorded as bad debt and that subsequent borrowing is rejected while the deficit remains.

**Interpretation limits:** gross input is temporary attacker capital committed, not net economic loss. Net WSOBY exposure and residual SUSD inventory are local token cash-flow measurements only. The reverse swap is a deterministic counter-trade, not a profit-maximizing arbitrageur. The tests exclude gas, financing costs, MEV, external venues, block-by-block competition, LP incentives/withdrawal strategies, and real-world liquidity replenishment. The pool uses test tokens and is not a fork of the live SOBYA market. No dollar-denominated attacker cost, production loss budget, safe reserve floor, LTV, or debt ceiling can be inferred from these regressions.

A successful run is a regression check, not an audit or proof of solvency. Production activation remains blocked until fork-based calibration with actual pool depth, independent review, and an explicitly approved maximum loss budget. The SOBY/SUSD TWAP still does not establish SUSD/USD or a $1 redemption promise.


## 15. Disposable SOBYA-mainnet-fork economic integration

`SOBYMainnetForkEconomicTest` now exercises the SUSD risk path against the **already deployed SOBYA WSOBY, Factory, and cumulative TWAP Oracle addresses** on the disposable mainnet fork used by CI. It verifies their on-chain bytecode and the Oracle-to-Factory link, then creates a fresh SUSD token, its pair in the deployed Factory, the market adapter, valuation, and vault only inside the fork.

The scenario uses explicit, non-overlapping test allocations: 1,000,000 WSOBY escrowed as bootstrap collateral, 10,000 WSOBY plus 10,000 SUSD in the ephemeral pair, 1,000 WSOBY for a separate borrower, and 700,000 WSOBY as the attacker's gross sell input. Fork native SOBY is funded with Foundry's `vm.deal`; this is test-only balance injection, not evidence of owner-held or available production capital.

After a fresh 30-minute baseline TWAP, the borrower opens 100 SUSD debt at the 10% LTV ceiling. The attacker sells 700,000 WSOBY into the pair, then performs a reverse-flow counter-trade spending one tenth of the SUSD proceeds. The test emits a `ForkAttackMetrics` event recording gross WSOBY sold, SUSD output, WSOBY bought back, net WSOBY exposure, SUSD retained after liquidation, initial/stressed TWAP prices, and recorded bad debt. After another 30-minute TWAP interval it verifies the market price has moved below one tenth of its baseline, liquidates the stressed borrower using actual SUSD held by the test liquidator, checks residual bad-debt accounting, and confirms new borrowing is frozen.

**Fork scope and limitations:** the deployed DEX infrastructure and chain state are real fork state, but SUSD, its pair, pool reserves, and the vault are newly deployed/seeded only in the disposable fork. The test therefore does not claim that a live SUSD market exists. The 700,000 WSOBY is injected test capital; the counter-trade is deterministic rather than an independent profit-seeking arbitrageur; and the scenario does not model gas economics, external venues, competing MEV, organic liquidity providers, or capital constraints on real holders. It is a higher-fidelity integration regression, not a production manipulation-cost estimate, independent audit, or proof of solvency.

No production parameters, deployed contracts, balances, or release gates are changed by this test. No transaction is broadcast to SOBYA Mainnet. The SOBY/SUSD TWAP remains incapable of establishing SUSD/USD or a dollar redemption promise.


### Observed disposable-fork trace (CI head `a78e25096e07b16772e234d375f2b085c5b83f2e`, run `46672478067`)

The `ForkAttackMetrics` event emitted by the passing fork test recorded the following values. The current test code seeds the ephemeral pair with **10,000 WSOBY + 10,000 SUSD** (not 100,000 on each side), then sells 700,000 WSOBY into it:

| Metric | Latest fork trace |
|---|---:|
| Initial pair reserves | 10,000 WSOBY + 10,000 SUSD |
| Gross WSOBY sold | 700,000 |
| SUSD received from attack | 9,858.737110 |
| WSOBY bought back in counter-trade | 620,782.309715 |
| Net WSOBY exposure after counter-trade | 79,217.690285 |
| SUSD retained after liquidation | 8,860.831442 |
| Initial TWAP | 1.000000 SUSD/WSOBY |
| Stressed TWAP | 0.012633555 SUSD/WSOBY |
| Recorded residual bad debt | 87.968043 SUSD |

This trace shows that the modeled shock drove the TWAP down by about **98.74%** and left about **87.97 SUSD** of the borrower's initial 100 SUSD debt recorded as bad debt. The test passes because it verifies that the oracle captures the shock, liquidation records the residual deficit, and borrowing freezes; it does **not** pass because the system resisted the shock or kept losses below an approved budget. The 700,000 WSOBY was injected with `vm.deal`, the reverse trade is deterministic, and the pair is ephemeral fork state. These figures are not a live-market attack-cost estimate, USD-denominated loss, or evidence of available production capital. The trace also does not establish the cheapest attack, a safe reserve floor, or a production loss budget.

## 13. Manipulation-cost, liquidity-withdrawal, and loss-bound regressions

The adversarial suite now adds two measurable regressions against the actual local SOBYA V2 pair → TWAP oracle → market oracle → valuation path:

- `testMeasuredShockCostAndThirtyMinuteTwapCapture` records the starting WSOBY/SUSD reserves, the exact WSOBY input committed by the attacker, SUSD output, post-trade spot ratio, and the TWAP after a full 30-minute manipulated interval. It emits `AttackCostMetrics` so CI logs preserve the measurements. The fixture is a synthetic 1,000 WSOBY / 2,000 SUSD pool and a 5,000 WSOBY shock; this is a reproducible test vector, **not** an estimate of live-market attack cost.
- `testLpWithdrawalBelowReserveFloorDisablesCollateralValuation` removes 99.9% of the test LP position after a valid historical TWAP exists. It asserts that the market oracle rejects the now-thin reserves and the vault valuation fails closed instead of continuing to price collateral from stale historical depth.

The sustained-collapse regression now also asserts that both total debt and recorded bad debt remain at or below the immutable **100,000 SUSD** global debt cap. This is the hard upper bound on nominal protocol credit exposure in SUSD units, assuming all debt is fully unrecoverable. It is **not** a USD loss limit, does not make SUSD worth one dollar, and does not guarantee that 100,000 SUSD can be repaid or redeemed.

### What these checks establish—and what they do not

- A 30-minute TWAP is not immune to a manipulation that is maintained through the observation interval. The new test deliberately demonstrates capture of a sustained shock rather than claiming to prevent it.
- Reserve floors stop valuation when LP withdrawals leave the pool too thin. They do not stop LPs from withdrawing, guarantee that liquidity remains, or guarantee that a liquidator has SUSD available.
- The 100,000 SUSD cap bounds the maximum nominal debt/bad-debt accounting exposure. Actual economic loss in SOBY, SUSD, or USD depends on realizable recovery value, market depth, and whether SUSD itself retains value; no USD loss ceiling can be honestly asserted without a defensible external SUSD/USD reference and redemption/liquidity mechanism.
- The suite does not yet prove the cheapest adversarial strategy across external venues, repeated block-level manipulation, MEV competition, flash liquidity, LP coordination, or capital financing. The production attack cost is therefore **unknown**, not zero and not the synthetic fixture input.
- A price-deviation circuit breaker is not silently added: without an independent reference, a breaker can be manipulated itself or can disable liquidation during a genuine market crash. The current safe response to thin/unavailable observations is to block borrowing and collateral withdrawals, preserve repayment, and keep liquidation available only when a valid market TWAP and an actual SUSD-paying liquidator exist.

**Release consequence:** the selected 100,000 SUSD cap is a hard maximum exposure, not a declaration that the system is safe to activate. Keep deployment and bootstrap locked. Do not enable public borrowing until a separately reviewed live-liquidity and liquidation-capacity assessment is completed.
