# SOBYA DEX mainnet deployment record and reference guide

> **Current status — LIVE:** SOBYA DEX contracts are deployed on SOBYA Mainnet, the WSOBY/SUSD liquidity pool is funded, and swaps have been successfully executed in both directions. Public trading and liquidity management are available through the [SOBYA DEX interface](https://snforem-cpu.github.io/sobya-chain/dex/). The one-time deployment and pool-seeding steps below document the completed setup; they are not outstanding launch requirements.

## Deployment model
The original deployment was owner-signed and was never run by GitHub Actions. It created four contracts: WSOBY, Factory, TWAP Oracle, and Router. The compile-time approval gate (`DEPLOYMENT_APPROVED = false`) remains closed for any future contract redeployment; it does not disable the already deployed DEX or its live swap functions. Do not treat a local test, RPC preflight, or fork simulation as production approval. Any future contract deployment requires a separate release review and explicit local wallet authorization.

This document records the completed owner-controlled deployment and initial liquidity process for technical reference. No private key is needed for the read-only preflight.

## Requirements
- Foundry installed locally (`cast` and `forge`).
- SOBYA EVM RPC: `https://sobya-evm-rpc.nodesafe-dapp.xyz`.
- Expected EVM chain ID: `357812033857`.
- Owner-controlled wallet with enough native SOBY for four contract creations and a safety margin.
- A local encrypted Foundry keystore. Never paste a private key or seed phrase into ChatGPT, GitHub, a website, or a repository file.

## 1. Read-only RPC preflight
From the repository root:

```sh
sh contracts/script/check-sobya-mainnet.sh
```

The script checks the EVM RPC chain ID, latest block number, and gas-price response. It is read-only: it does not access a wallet or send transactions. Stop if it fails. A successful preflight proves basic RPC reachability only; it does not prove contract compatibility or safety.

## 2. Prepare a local Foundry keystore
From the repository's `contracts` directory, import the owner's wallet into Foundry's encrypted local keystore:

```sh
cast wallet import sobya-owner --interactive
cast wallet address --account sobya-owner
```

Enter the private key only into Foundry's local interactive prompt. Choose a strong keystore password. Do not put the key in a shell command, environment variable, `.env` file, GitHub, a website, or this chat. Keep the keystore and password on your own device. Verify the displayed address carefully.

## 3. Confirm network and funding
```sh
export SOBYA_RPC="https://sobya-evm-rpc.nodesafe-dapp.xyz"
cast chain-id --rpc-url "$SOBYA_RPC"
cast block-number --rpc-url "$SOBYA_RPC"
cast balance <OWNER_ADDRESS> --rpc-url "$SOBYA_RPC"
```

The EVM chain ID must be exactly `357812033857`. Confirm the owner address and ensure sufficient native SOBY for four contract deployments plus a margin. Do not proceed on a different chain or with uncertain gas funding.

## 4. Approval gate and simulation
The current source contains:

```solidity
bool private constant DEPLOYMENT_APPROVED = false;
```

This is an intentional release lock. Do not change it merely to run a simulation. A separately reviewed release change and explicit owner approval are required before a broadcast.

After an authorized release has changed the gate, simulate without broadcasting:

```sh
forge script script/DeploySobyaDex.s.sol:DeploySobyaDex --rpc-url "$SOBYA_RPC" --account sobya-owner
```

Review the full output, deployer address, four predicted creations, constructor arguments, and estimated gas. Stop on any warning, mismatch, or unexpected address.

## 5. Owner-signed deployment
Only after the simulation has been reviewed and the owner explicitly decides to proceed:

```sh
forge script script/DeploySobyaDex.s.sol:DeploySobyaDex --rpc-url "$SOBYA_RPC" --account sobya-owner --broadcast
```

Foundry will request the local keystore password when needed. The owner must verify the MetaMask/keystore account, SOBYA Mainnet network, and gas estimate before authorizing. Keep transaction hashes and receipts.

## 6. Verify all four deployments
For each deployment transaction, confirm on the SOBYA explorer:
- Successful receipt and expected sender.
- Contract-creation receipt and non-empty deployed contract address.
- WSOBY name `Wrapped SOBYA`, symbol `WSOBY`, 18 decimals, and no premint.
- Oracle `factory()` equals the deployed Factory.
- Router `factory()` and `wrappedSoby()` equal the deployed Factory and WSOBY.
- Factory starts with no pairs unless an intentional pair creation has already occurred.

Do not publish addresses copied from simulation output. Use only addresses from confirmed mainnet receipts. If any constructor relationship or receipt is wrong, stop and do not open the DEX frontend.

## 7. Publish configuration and verify user flows
Only after all four addresses are independently read back from the live chain should a reviewed change populate `dex/config.json` fields `wrappedSoby`, `factory`, `oracle`, and `router`, and set `deploymentStatus` to `ready`. Then publish the static frontend.

Owner-led smoke test, beginning with tiny amounts:
1. Connect MetaMask to SOBYA Mainnet and verify the chain ID.
2. Confirm WSOBY deposit/withdrawal round-trip and balances.
3. Create a test pair and verify Factory registration.
4. Add a tiny amount of liquidity; verify reserves and LP-token balances.
5. Execute a tiny swap in each direction; verify receipts, output amounts, and fee accounting.
6. Remove a small portion of liquidity and verify returned tokens.
7. Wait at least 30 minutes before testing the Oracle's first valid TWAP observation; verify stale/too-short observations are rejected.
8. Record transaction hashes and compare every balance/reserve change with expected values. Stop on any mismatch; do not invite public liquidity until the owner has reviewed results.

## Critical limitations
- No independent smart-contract audit is represented by this guide.
- The TWAP Oracle is a pool-specific time-weighted reference with a 30-minute minimum and 2-hour maximum observation window. It is NOT a global price oracle, USD feed, proof of market-wide value, or safe collateral price by itself.
- The AMM supports ordinary ERC-20 token pairs; it does not create or guarantee genuine USDT.
- A successful read-only RPC preflight or local Foundry test is not proof of live contract correctness.
- Never disclose a seed phrase/private key or upload it to GitHub Actions. The owner signs deployment locally.

---

# SUSD mainnet deployment and bootstrap — operator reference

**Historical status:** SUSD and the WSOBY/SUSD market pair have since been deployed on SOBYA Mainnet, the pool is funded, and swaps have been exercised in both directions. This section preserves the original deployment and bootstrap procedure for auditability; it is not a pending launch checklist. Do not rerun deployment or bootstrap scripts on mainnet. First reconcile the live SUSD, vault, oracle, pair, bootstrap flag, balances and reserves against the current on-chain state.

## Existing SOBYA DEX addresses

The existing DEX addresses are published in `dex/config.json` (`deploymentStatus: verified`). The SUSD deployment script documents the original release sequence and its preflight checks. Treat its example environment values as historical configuration; use the live contract addresses and state when auditing the deployed system.

| Contract | Address |
|---|---|
| WSOBY | `0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c` |
| Factory | `0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e` |
| TWAP Oracle | `0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4` |
| Router | `0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D` |

## Selected immutable launch parameters

| Setting | Value |
|---|---:|
| Global debt cap | 100,000 SUSD |
| One-time bootstrap cap | 100,000 SUSD |
| Initial bootstrap issuance | 70,000 SUSD |
| Bootstrap collateral locked | 7,000,000 WSOBY |
| Initial pool seed (separate from collateral) | 700,000 WSOBY + 70,000 SUSD |
| SOBY held outside the pool as liquidity reserve | 300,000 SOBY |
| Oracle minimum WSOBY reserve | 350,000 WSOBY |
| Oracle minimum SUSD reserve | 35,000 SUSD |
| Maximum LTV | 10% |
| Liquidation ratio | 300% |
| Liquidation bonus | 5% |
| TWAP observation window | 30 minutes to 2 hours |

All token amounts use 18 decimals. The proposed bootstrap position starts at 10% LTV / 1,000% collateralization only if the initial pool ratio is 0.1 SUSD per SOBY. This is the initial market ratio used by the protocol's collateral calculations; SUSD's published USD reference is supported by its cash reserve.

## Local environment values (do not commit a populated .env)

Create a local, untracked `contracts/.env.susd.local` file or export these values in your private shell. Do not add private keys, seed phrases, keystore passwords, or RPC credentials to this file. The deployer/admin address must be the same owner-controlled wallet for both scripts. Set the bootstrap recipient to the wallet that will hold the bootstrap SUSD and provide the separate pool seed; do not guess or copy an address from simulation output.

```sh
export SOBYA_RPC='https://sobya-evm-rpc.nodesafe-dapp.xyz'
export SUSD_WSOBY_ADDRESS='0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c'
export SUSD_FACTORY_ADDRESS='0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e'
export SUSD_TWAP_ORACLE_ADDRESS='0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4'
export SUSD_ROUTER_ADDRESS='0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D'
export SUSD_GLOBAL_DEBT_CAP='100000000000000000000000'
export SUSD_BOOTSTRAP_DEBT_CAP='100000000000000000000000'
export SUSD_MIN_WSOBY_RESERVE='350000000000000000000000'
export SUSD_MIN_SUSD_RESERVE='35000000000000000000000'

# Set these only after selecting and independently verifying the intended wallet addresses:
export SUSD_ADMIN_ADDRESS='<OWNER_ADDRESS>'
export SUSD_BOOTSTRAP_RECIPIENT='<POOL_AND_BOOTSTRAP_RECIPIENT_ADDRESS>'
export SUSD_ADDRESS='<SUSD_ADDRESS_FROM_CONFIRMED_DEPLOYMENT_RECEIPT>'
export WSOBY_ADDRESS="$SUSD_WSOBY_ADDRESS"
export SUSD_VAULT_ADDRESS='<VAULT_ADDRESS_FROM_CONFIRMED_DEPLOYMENT_RECEIPT>'
export SUSD_BOOTSTRAP_WSOBY_AMOUNT='7000000000000000000000000'
export SUSD_BOOTSTRAP_MINT_AMOUNT='70000000000000000000000'
```

**Automated read-only check:** after exporting the RPC, wallet and contract-address variables above, run this from the repository root:

```sh
bash contracts/script/susd-preflight.sh
```

The script checks the live chain ID, latest block, wallet's native SOBY balance, bytecode at the four configured DEX addresses, WSOBY decimals, and the Oracle/Router contract relationships. It does not read a private key, sign, or broadcast. It must pass before proceeding to any separate deployment review. The wallet address belongs only in your local shell environment; do not commit it to this repository.

**Important funding arithmetic:** bootstrap wraps and locks 7,000,000 native SOBY as WSOBY. The pool seed requires a further 700,000 WSOBY (or native SOBY to wrap separately) plus the 70,000 SUSD minted to the recipient. Therefore plan for at least **7,700,000 SOBY in total**, plus deployment gas and a safety margin, if the same wallet funds both collateral and pool. The additional 300,000 SOBY reserve remains outside the pool. Do not count the locked 7m collateral as pool liquidity.

## Read-only preflight before any release

From the `contracts` directory, verify chain and wallet:

```sh
cast chain-id --rpc-url "$SOBYA_RPC"
cast block-number --rpc-url "$SOBYA_RPC"
cast balance "$SUSD_ADMIN_ADDRESS" --rpc-url "$SOBYA_RPC"
cast code "$SUSD_WSOBY_ADDRESS" --rpc-url "$SOBYA_RPC"
cast call "$SUSD_WSOBY_ADDRESS" 'decimals()(uint8)' --rpc-url "$SOBYA_RPC"
cast call "$SUSD_TWAP_ORACLE_ADDRESS" 'factory()(address)' --rpc-url "$SOBYA_RPC"
cast call "$SUSD_ROUTER_ADDRESS" 'factory()(address)' --rpc-url "$SOBYA_RPC"
cast call "$SUSD_ROUTER_ADDRESS" 'wrappedSoby()(address)' --rpc-url "$SOBYA_RPC"
# After SUSD deployment, verify the factory pair:
cast call "$SUSD_FACTORY_ADDRESS" 'getPair(address,address)(address)' "$SUSD_WSOBY_ADDRESS" "$SUSD_ADDRESS" --rpc-url "$SOBYA_RPC"
```

The chain ID must be `357812033857`; WSOBY decimals must be 18; TWAP `factory()` must equal the configured Factory; and Router `factory()` / `wrappedSoby()` must equal the configured Factory / WSOBY. The last `getPair` read is only applicable after SUSD has been deployed. Stop on any mismatch, missing bytecode, insufficient funds, or unexpected wallet address.

## Transaction order and hard stops

1. **Deploy core only after a separate release review.** `DeploySUSD.s.sol` deploys SUSD, creates/reuses the SUSD pair, deploys the market oracle, valuation and vault, then binds the vault once. It does not issue SUSD or seed liquidity. Record all confirmed addresses from successful mainnet receipts.
2. **Verify deployment receipts and immutable parameters.** Confirm SUSD/vault/oracle/valuation/pair addresses, `SUSD.vault()`, vault admin, token pair identity, global/bootstrap caps, reserve thresholds, LTV, liquidation ratio, and bonus. Do not use predicted/simulation addresses as deployed addresses.
3. **Bootstrap only after confirming the deployed vault.** `BootstrapSUSD.s.sol` wraps 7m native SOBY, approves the vault, locks the WSOBY and issues 70k SUSD to the configured recipient. It is one-time and irreversible in the normal flow. Confirm the recipient, admin, balances, and exact amounts before any approval.
4. **Seed the pool as a separate owner action.** Add exactly 700k WSOBY + 70k SUSD to the newly created pair through the verified Router, with explicit minimum amounts and deadline. This is not performed by either current SUSD script. Confirm reserves are in the intended ratio and above the 350k/35k oracle floors.
5. **Wait for a valid TWAP.** Do not enable borrowing immediately after adding liquidity. Wait for at least the configured 30-minute minimum observation window, then verify a fresh, valid TWAP and reserve floors. Check small swaps and price impact before enabling any public borrowing.

## Release locks and current state

- `DEPLOYMENT_APPROVED` in `DeploySUSD.s.sol` is `true` on this release-preparation branch; the script pins the broadcast signer to `SUSD_ADMIN_ADDRESS`.
- `BOOTSTRAP_APPROVED` in `BootstrapSUSD.s.sol` is `true` on this release-preparation branch; the script requires the configured admin to match the vault admin.
- Keep both gates locked until the owner separately approves the exact transaction sequence and wallet addresses. Do not set either gate to true merely to make a simulation pass.
- Historical deployment note: SUSD, its vault binding, bootstrap issuance and the funded WSOBY/SUSD pool have since been completed on SOBYA Mainnet. This checklist is retained as an operational record only; do not rerun these steps against the live deployment.
- The selected reserve floors are DEX depth controls. The SUSD/SOBY TWAP reports the live exchange rate for the trading pair, while SUSD's 1:1 USD reference is supported by the published SafeHaven cash reserve.
- If the final available balances cannot fund the 7m collateral plus 700k separate pool side and gas, stop and resize the launch profile through a new risk review; do not silently borrow from the safety or expansion reserves.

## Owner signing runbook (SUSD)

All commands below are run locally from `contracts/`. The GitHub Actions secret is not automatically available to your local shell: set the public wallet address locally as `SUSD_ADMIN_ADDRESS`. Never export or paste a private key or seed phrase.

### A. Local signer and environment

Import the wallet into Foundry's encrypted keystore on your own device (skip if already imported):

```sh
cast wallet import sobya-owner --interactive
cast wallet address --account sobya-owner
```

Confirm that the displayed address is exactly the intended owner wallet, then set:

```sh
export SOBYA_RPC='https://sobya-evm-rpc.nodesafe-dapp.xyz'
export SUSD_ADMIN_ADDRESS='0x15f94a243Ed60536Db51aA993A67d3F2Ea03f60f'
export SUSD_WSOBY_ADDRESS='0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c'
export SUSD_FACTORY_ADDRESS='0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e'
export SUSD_TWAP_ORACLE_ADDRESS='0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4'
export SUSD_ROUTER_ADDRESS='0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D'
export SUSD_GLOBAL_DEBT_CAP='100000000000000000000000'
export SUSD_BOOTSTRAP_DEBT_CAP='100000000000000000000000'
export SUSD_MIN_WSOBY_RESERVE='350000000000000000000000'
export SUSD_MIN_SUSD_RESERVE='35000000000000000000000'
export SUSD_BOOTSTRAP_RECIPIENT="$SUSD_ADMIN_ADDRESS"
export WSOBY_ADDRESS="$SUSD_WSOBY_ADDRESS"
export SUSD_BOOTSTRAP_WSOBY_AMOUNT='7000000000000000000000000'
export SUSD_BOOTSTRAP_MINT_AMOUNT='70000000000000000000000'
export SUSD_POOL_WSOBY_AMOUNT='700000000000000000000000'
export SUSD_POOL_SUSD_AMOUNT='70000000000000000000000'
```

### B. Read-only preflight and deployment simulation

```sh
bash script/susd-preflight.sh
forge script script/DeploySUSD.s.sol:DeploySUSD --rpc-url "$SOBYA_RPC" --account sobya-owner
```

The first command is read-only. The second simulates only; without `--broadcast`, it does not send transactions. Check the simulated sender is the configured admin and inspect every predicted contract creation and gas estimate. Stop if any address, chain, balance, or estimate is unexpected.

### C. Sign and broadcast core deployment

Only after reviewing the simulation, run:

```sh
forge script script/DeploySUSD.s.sol:DeploySUSD --rpc-url "$SOBYA_RPC" --account sobya-owner --broadcast
```

Save the confirmed mainnet addresses from successful receipts and logs. Then set the two deployment outputs locally (do not guess addresses):

```sh
export SUSD_ADDRESS='<confirmed SUSD contract address>'
export SUSD_VAULT_ADDRESS='<confirmed vault contract address>'
```

Also verify the emitted pair, market-oracle and valuation addresses, the SUSD vault binding, and all constructor parameters directly on the explorer/RPC before continuing.

### D. Simulate, then sign the one-time bootstrap

```sh
forge script script/BootstrapSUSD.s.sol:BootstrapSUSD --rpc-url "$SOBYA_RPC" --account sobya-owner
forge script script/BootstrapSUSD.s.sol:BootstrapSUSD --rpc-url "$SOBYA_RPC" --account sobya-owner --broadcast
```

This is a one-time operation: it wraps and locks 7,000,000 native SOBY as WSOBY and issues 70,000 SUSD to the configured recipient. Verify the recipient, vault admin, collateral amount, debt amount and balances before the broadcast. Do not rerun after `bootstrapUsed()` becomes true.

### E. Simulate, then sign initial pool seed

The separate `SeedSUSDPool.s.sol` script is pinned to the same owner address. It requires the canonical, empty WSOBY/SUSD pair, a 70,000 SUSD balance, the deployed vault relationships, and exactly 700,000 native SOBY plus 70,000 SUSD. It wraps the additional 700,000 SOBY, approves both tokens, and calls the existing Router's verified `addLiquidity` method with exact minimum amounts (zero slippage allowance).

```sh
forge script script/SeedSUSDPool.s.sol:SeedSUSDPool --rpc-url "$SOBYA_RPC" --account sobya-owner
forge script script/SeedSUSDPool.s.sol:SeedSUSDPool --rpc-url "$SOBYA_RPC" --account sobya-owner --broadcast
```

The wallet therefore needs 7,700,000 native SOBY in total for collateral plus pool seed, and enough additional SOBY for deployment gas and a margin. The 300,000 SOBY outside-pool reserve remains separate. If the simulation fails or any precondition is false, stop; do not bypass the check or change amounts ad hoc.

### F. After pool seeding

Verify actual pair reserves are 700,000 WSOBY and 70,000 SUSD (subject only to the pair's exact token accounting), the LP tokens were minted to the owner, and both reserve floors are satisfied. Keep borrowing disabled until the configured 30-minute minimum TWAP observation window has elapsed and the live oracle returns a valid observation. Pool seeding initializes the live SOBY/SUSD market. SUSD's cash reserve backing is documented separately in the official reserve statement.


## MetaMask mobile wallet interface

The owner-facing browser flow is available at:

- GitHub Pages: `https://snforem-cpu.github.io/sobya-chain/dex/susd/`
- Source: `dex/susd/index.html`

Connect MetaMask on SOBYA Mainnet. Stage 1 deploys SUSD, creates the canonical WSOBY/SUSD pair, deploys the market oracle, valuation and vault, then configures the token's one-time vault binding. Stage 2 wraps and locks 7,000,000 SOBY and performs the 70,000 SUSD one-time bootstrap. Stage 3 wraps another 700,000 SOBY and adds the 700,000 WSOBY / 70,000 SUSD initial pool liquidity using the existing Router. Each on-chain operation requests a separate MetaMask approval; the page never receives a private key.

The page checks the existing DEX bytecode and constructor links, verifies exported artifact SHA-256 hashes, records transaction hashes and deployment addresses in browser-local storage, and provides a read-only transaction/receipt recovery panel. If a transaction is pending or its receipt cannot be read, inspect the saved hash before retrying; the UI is designed to avoid duplicate deployment and funding transactions.

The GitHub Pages workflow compiles contracts and exports the SUSD and DEX browser artifacts before publishing the site. The separate DEX contract deployer remains locked to prevent accidental redeployment of existing contracts; this does not affect live swaps or liquidity operations on the main DEX interface. The SUSD deployment, bootstrap, and initial pool-seed sequence described above are completed historical operations. Every new user transaction on the live DEX is initiated and approved by the wallet owner in MetaMask.
