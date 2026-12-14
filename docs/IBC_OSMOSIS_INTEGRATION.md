# SOBYA ↔ Osmosis IBC integration

## Objective

Enable holders to move native SOBY (`asobya`) from SOBYA to Osmosis through standard ICS-20, trade it against assets with existing Osmosis liquidity, and return it to SOBYA. WSOBY and SUSD are optional separate ERC-20 assets; neither is required to make native SOBY transferable. This document is an implementation and release gate; it does not authorize mainnet transactions, validator restarts, software upgrades, or liquidity movements.

## Findings from the current `main` source

- SOBYA already wires IBC core, ICS-20 transfer, Tendermint light clients, and the transfer routers.
- The IBC transfer stack already wraps ICS-20 with Cosmos EVM's ERC-20 v1 and v2 middleware.
- Cosmos EVM's ICS-20 precompile is included in SOBYA's default active precompile set at `0x0000000000000000000000000000000000000802`. The production-genesis initializer also includes this address. This proves source/genesis intent, not the active parameters of the running mainnet.
- The ERC-20 module is wired into the app and its genesis module is registered. The current production-genesis initializer does not explicitly seed WSOBY or SUSD token-pair mappings.
- `x/erc20` does not register REST routes in Cosmos EVM v0.6.0. Therefore an HTTP `/cosmos/erc20/v1/token_pairs` response of `UNIMPLEMENTED` is not evidence that the module or mappings are absent. Query the module over its supported gRPC/query interface or inspect state with an authorized node query.
- The live REST observations supplied during this investigation showed no IBC clients and no channels, and only a localhost connection. There is no live SOBYA↔Osmosis path demonstrated by those observations.

## Intended asset path

### 1. Optional WSOBY and SUSD ERC-20 token-pair registration

`x/erc20` v0.6.0 registers an external ERC-20 with `MsgRegisterERC20`. Registration creates a distinct bank denomination of the form `erc20:<contract-address>` and an `OWNER_EXTERNAL` token pair; it does **not** map that contract onto native `asobya`, and it does not create a swap pool. The `RegisterERC20` message is permissionless only when the live `PermissionlessRegistration` parameter is true; otherwise it requires the governance authority. Query the live state with the node's CLI over gRPC: `sobyad query erc20 params` and `sobyad query erc20 token-pairs` (the REST route is not registered in v0.6.0).

For an ERC-20 IBC transfer, the ICS-20 EVM precompile looks up the registered pair. If the sender lacks enough bank-denom balance, it converts only the shortfall from ERC-20 into the bank representation, then sends that denom through ICS-20. On receipt at SOBYA, the ERC-20 middleware converts a matching registered external-token denom back to the original ERC-20. If the pair is missing/disabled or global ERC-20 conversion is disabled, the precompile falls back to a normal bank-coin IBC transfer; it does not magically convert an arbitrary contract.

Before registering either contract, verify on the running chain:

- `x/erc20` global conversion is enabled.
- Whether `PermissionlessRegistration` is enabled; otherwise registration requires the configured governance authority.
- The exact token-pair denom generated for each contract and the pair's owner/enabled state.
- The registered contract address, decimals, and balances match the deployed contracts.

Candidate contracts from the repository's current deployment record:

- WSOBY: `0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c` → expected bank denom `erc20:0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c`.
- SUSD: `0xf111e9FFd085fC5Bf678Bc3200E531B956A6D363` → expected bank denom `erc20:0xf111e9FFd085fC5Bf678Bc3200E531B956A6D363`.

The address casing in the canonical denom should be taken from the node's returned `token_pairs` state, not reconstructed for a transaction.

Do not map WSOBY to native `asobya` merely because WSOBY is redeemable 1:1 for native SOBY. WSOBY is a separate ERC-20 wrapper contract; its IBC denom and accounting must remain explicit so the same underlying SOBY is not counted twice.

SUSD must also retain its own denomination and supply controls. Its contract restricts mint/burn to the configured vault. The IBC conversion path must escrow the user's existing SUSD in the ERC-20 module account and issue the corresponding bank representation; the return path must release the escrowed SUSD and burn the bank representation. No bridge path may mint additional SUSD or bypass the vault.

The current WSOBY and SUSD contracts expose standard ERC-20 `transfer` / `transferFrom` methods and 18 decimals. That is a useful compatibility prerequisite, not a completed interoperability test.

### 2. Required native SOBY ICS-20 transfer path

Native SOBY is the first target. It is a Cosmos bank coin (`asobya`) and uses the standard `ibc-transfer` ICS-20 `MsgTransfer` path. It does not require an ERC-20 token pair, WSOBY registration, SUSD registration, or the EVM ICS-20 precompile. The ICS-20 precompile at `0x0000000000000000000000000000000000000802` is relevant only when an EVM contract/user is transferring ERC-20 balances. WSOBY and SUSD require their own enabled `OWNER_EXTERNAL` pairs for that separate route, and their bank denoms remain distinct from `asobya`. The transfer call requires the source port/channel, denom, amount, sender, Osmosis receiver, timeout, and memo.

Do not send a production transfer until all of these are proven:

- The standard `transfer` port is bound and transfer send/receive are enabled in the live module parameters.
- The selected transfer channel is OPEN and its connection/client are OPEN and healthy on both chains.
- A local two-chain native `asobya` test proves send, receive, voucher creation, return transfer, and voucher burn.
- The packet amount, source debit, destination voucher, and restored source balance reconcile exactly.
- Separate ERC-20 tests cover WSOBY/SUSD escrow and conversion only if those optional assets are later enabled.

### 3. Osmosis connection and asset listing

The network operators must establish a Tendermint client, connection, and ICS-20 channel between `sobya-1` and `osmosis-1`, with a functioning relayer on both directions. A channel on only one chain is not enough; both channel ends and both clients must be healthy.

After the channel is proven:

1. Register SOBYA chain metadata and the relevant asset metadata in the Cosmos Chain Registry, including the IBC channel pair.
2. Ensure a supported wallet can add SOBYA and sign the required transfers.
3. Submit/verify the corresponding Osmosis asset configuration. The Osmosis assetlist automation detects registered assets with IBC connections; frontend appearance still depends on metadata and transfer validation.
4. Verify deposit and withdrawal from the Osmosis interface with a small test amount before enabling general use.

An unverified asset may be available with the frontend's unverified-assets setting enabled. Verified/default visibility has separate liquidity and market-depth requirements.

## Liquidity and market access

IBC transports assets; it does not create a trading market. For SOBY to be swappable into USDC, USDT, ATOM, OSMO, or another asset on Osmosis, there must be a usable pool or route with real quote-side liquidity.

The intended low-capital approach is to evaluate a conservative allocation from assets already held outside the existing SOBYA DEX pool. Do not assume the historical wallet reserve or old pool balances are still available. First read the live balances, LP ownership, pool reserves, SUSD supply/debt, and vault collateral. Never withdraw from the existing DEX pool or move reserve-backed SUSD without a separate impact and solvency calculation.

Moving assets from the existing pool to Osmosis redistributes liquidity; it does not create new liquidity. If no quote asset can be supplied, the Osmosis listing may exist but users will not have a meaningful route into other currencies.

## Required implementation and test work

### Code/test work

- A read-only preflight script is provided at `scripts/probe-ibc-readiness.sh`. It checks the live SOBYA chain identity and whether an external IBC client, open connection, and open `transfer` channel are visible. It does not require optional ERC-20 mappings and does not submit transactions.
- `sobya/app/ibc_native_soby_roundtrip_test.go` exercises native `asobya` send, voucher receipt, return transfer, and voucher burn across two in-process SOBYA apps using standard ICS-20. This is the primary regression test for the user's native SOBY objective.
- `sobya/app/ibc_external_erc20_roundtrip_test.go` separately exercises optional ERC-20 middleware fixtures. It does not deploy the production WSOBY/SUSD bytecode.
- Test the complete native lifecycle: `asobya` → IBC voucher → return packet → restored `asobya`. Keep optional ERC-20 escrow/return tests separate.
- Include failed acknowledgement and timeout/refund tests, replay protection, decimals, fee handling, and exact escrow/supply invariants.
- Add a release checklist for the relayer, client/connection/channel health, asset registry, wallet chain suggestion, and Osmosis deposit/withdraw/swap UI.

### Read-only verification commands

The `x/erc20` query service is gRPC-enabled and the module CLI exposes `sobyad query erc20 params` and `sobyad query erc20 token-pairs`. Its REST route registration is intentionally a no-op in Cosmos EVM v0.6.0; `UNIMPLEMENTED` from `/cosmos/erc20/...` is therefore expected. The gRPC service method is `/cosmos.evm.erc20.v1.Query/TokenPairs`.

Run `scripts/probe-ibc-readiness.sh` from a trusted host with `curl` and `jq` installed:

```bash
SOBYA_RPC_URL=https://sobya-rpc.nodesafe-dapp.xyz \\
SOBYA_REST_URL=https://sobya-api.nodesafe-dapp.xyz \\
bash scripts/probe-ibc-readiness.sh
```

The script is read-only. It reports missing external IBC clients, connections, or transfer channels as blockers. It intentionally does not require `sobyad`, gRPC, EVM RPC, or ERC-20 token-pair registrations for the native SOBY path.

## Production contract compatibility review (source-level)

The repository's `contracts/src/WSOBY.sol` and `contracts/src/SUSD.sol` both expose the ERC-20 surface required by Cosmos EVM's external-token conversion path: `name()`, `symbol()`, `decimals()`, `balanceOf()`, and boolean-returning `transfer()`. Both use 18 decimals. The IBC conversion path escrows an existing token balance by calling `transfer` into the ERC-20 module account and releases it with `transfer` on return; it does not need to call token `mint` or `burn`.

This is important for SUSD: its `mint` and `burnFrom` remain restricted to the one-time configured vault. The IBC path must not request or receive vault authority, and the transport flow described here does not require that authority. For WSOBY, the IBC path locks existing wrapped tokens; it does not mint new WSOBY or call `withdraw` to release native SOBY.

This is a source-level compatibility review only. It does not substitute for a test against the exact deployed bytecode and live token-pair mappings on Mainnet.

## SOBYA two-chain regression test

`sobya/app/ibc_external_erc20_roundtrip_test.go` starts two in-process SOBYA applications using the same app wiring and the upstream Cosmos EVM v0.6.0 IBC test coordinator. It independently exercises two external ERC-20 test fixtures labelled WSOBY and SUSD: the ICS-20 EVM precompile's automatic ERC-20-to-bank conversion and send, counterparty voucher creation, reverse transfer, source-side ERC-20 restoration, and escrow release.

Important scope boundary: these are upstream minter/burner ERC-20 test fixtures, not the deployed WSOBY or vault-controlled SUSD production bytecode. This test validates the shared Cosmos EVM ERC-20/ICS-20 transport path and the SOBYA app wiring; it does not validate SUSD vault authorization, actual deployed contract compatibility, production balances, or an Osmosis relayer/pool. A separate contract-specific test using the actual SOBYA contract artifacts and a separate Osmosis counterpart test are still required.

The targeted CI command is:

```bash
cd sobya
go test -mod=readonly ./app -run '^TestSOBYAExternalERC20IBCRoundTrip

These steps cannot be completed by a repository commit alone:

- Query the live IBC client, connection, channel, and transfer-module parameters for the native `asobya` path.
- Query `x/erc20` params, token-pair state, and active EVM precompile parameters only if WSOBY or SUSD ERC-20 transfers are separately being enabled.
- Upgrade/restart validators only if a reviewed coordinated software upgrade is required.
- Create and maintain the IBC clients, connection, channel, and relayer.
- Submit any required governance proposal for ERC-20 module parameters or registration.
- Publish the chain/asset registry changes and test the Osmosis UI.
- Approve a specific liquidity allocation after reviewing the effect on SOBYA DEX and SUSD backing.

## Version and security gate

The repository currently pins Cosmos EVM v0.6.0. Cosmos EVM v0.6.6 includes an ERC-20 IBC refund-reconversion fix and is documented upstream as a state-breaking coordinated upgrade. Do not change the dependency version as an isolated code edit. Review the complete release notes, migration path, SDK/CometBFT compatibility, and validator coordination before deciding on an upgrade.

## Completion criteria

The native SOBY integration is complete only when a real, low-value `asobya` transfer succeeds from SOBYA to Osmosis and back, voucher/source balances reconcile, Osmosis can route a swap into at least one external quote asset, and deposit/withdraw work from a supported wallet and Osmosis UI. WSOBY and SUSD transfers are separate optional milestones and must preserve their own token-pair, escrow, and supply invariants.

A successful build, a configured precompile, an open channel, or an asset-listing PR alone is not completion.
 -count=1 -v
```

## Mainnet/operator work

These steps cannot be completed by a repository commit alone:

- Query the live `x/erc20` params and token-pair state.
- Confirm live EVM active static precompile parameters.
- Upgrade/restart validators only if a reviewed coordinated software upgrade is required.
- Create and maintain the IBC clients, connection, channel, and relayer.
- Submit any required governance proposal for ERC-20 module parameters or registration.
- Publish the chain/asset registry changes and test the Osmosis UI.
- Approve a specific liquidity allocation after reviewing the effect on SOBYA DEX and SUSD backing.

## Version and security gate

The repository currently pins Cosmos EVM v0.6.0. Cosmos EVM v0.6.6 includes an ERC-20 IBC refund-reconversion fix and is documented upstream as a state-breaking coordinated upgrade. Do not change the dependency version as an isolated code edit. Review the complete release notes, migration path, SDK/CometBFT compatibility, and validator coordination before deciding on an upgrade.

## Completion criteria

The native SOBY integration is complete only when a real, low-value `asobya` transfer succeeds from SOBYA to Osmosis and back, voucher/source balances reconcile, Osmosis can route a swap into at least one external quote asset, and deposit/withdraw work from a supported wallet and Osmosis UI. WSOBY and SUSD transfers are separate optional milestones and must preserve their own token-pair, escrow, and supply invariants.

A successful build, a configured precompile, an open channel, or an asset-listing PR alone is not completion.
