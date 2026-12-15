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

## Live endpoint verification (2026-12-15)

A read-only GitHub Actions run verified both published SOBYA Cosmos endpoint pairs against the live network:

- **BonyNode:** CometBFT RPC and REST both returned `sobya-1`, `catching_up=false`, matching latest block heights and matching block hashes. Its public RPC reports `tx_index=off`, however, and Hermes marks this endpoint unhealthy for some relayer features.
- **NodeSafe (Hermes primary):** CometBFT RPC and REST also returned `sobya-1`, `catching_up=false`, matching latest block heights and matching block hashes. Hermes health-check marks this endpoint healthy; use it as the relayer RPC unless a later probe shows otherwise.
- **SOBYA live IBC parameters:** `AllowedClients=["*"]`; ICS-20 `send_enabled=true` and `receive_enabled=true`.
- **Osmosis:** `osmosis-1`, `catching_up=false`; `07-tendermint` is allowed and ICS-20 send/receive are enabled.
- **gRPC:** BonyNode, NodeSafe, and Osmosis gRPC endpoints all negotiated TLS/HTTP2, exposed reflection, and answered the Cosmos latest-block query. BonyNode gRPC also returned the node config service response.
- **Timing parameters:** SOBYA unbonding period is `1814400s` (21 days), with bond denom `asobya`; Osmosis unbonding period is `1209600s` (14 days), with bond denom `uosmo`.
- **Remaining mainnet state gap:** SOBYA still has zero IBC clients, only `connection-localhost`, zero external open connections, and zero channels. No `transfer` channel exists yet.

An earlier diagnostic incorrectly treated JSON boolean `false` as missing because it used jq's `//` fallback operator. The probes now preserve the boolean value explicitly, and the validation workflow includes a regression check for both `true` and `false`. The corrected two-chain preflight passes.

Neither the public REST nor gRPC node-config routes exposed minimum gas prices. The repository's network-config validator expects `1000000000asobya` for SOBYA, while Osmosis Chain Registry lists a fixed minimum gas price of `0.03uosmo`; these are candidate Hermes values until the live operators' fee policy is confirmed. Do not broadcast relayer transactions until the SOBYA validator/operator minimum and the Osmosis fee policy are verified. All endpoint and parameter checks above are read-only; no mainnet state was changed.

## Do validators need to operate or authorize the IBC setup?

The IBC protocol does not require a validator to run Hermes or personally create the client, connection, or channel. A separately controlled account can submit the standard IBC messages, and an independently operated relayer can submit the counterparty handshake and packet updates. Those transactions are still included in blocks and finalized by SOBYA's validator consensus; this is not a way to bypass consensus.

The deciding chain-specific permission is the live IBC client parameter `AllowedClients`. If it contains `*` or `07-tendermint`, a normal signer can create the Tendermint client without a governance parameter change. If it excludes `07-tendermint`, the configured IBC governance authority must update that parameter first. This is a governance-authority requirement, not a requirement for validators to operate the relayer. The live parameter must be queried; do not infer it from source defaults.

The read-only probe now queries:

- `/ibc/core/client/v1/params` for `AllowedClients` and whether `07-tendermint` (or `*`) is permitted.
- `/ibc/apps/transfer/v1/params` for the live ICS-20 `send_enabled` and `receive_enabled` switches.
- Existing client, connection, and channel state to determine whether the SOBYA side of the path is already established.

No transactions are submitted by this probe. An independent signer and relayer still need funded fees, reliable RPC access, valid counterparty configuration for Osmosis, and permission to submit normal transactions. The relayer's account does not need validator keys. Validators remain necessary only as the consensus set that processes all chain transactions.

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
- The packet amount, source debit, destination voucher, and restored source balance reconcile after accounting for transaction and relayer fees.
- Separate ERC-20 tests cover WSOBY/SUSD escrow and conversion only if those optional assets are later enabled.

### 3. Osmosis connection and asset listing

The network operators must establish a Tendermint client, connection, and ICS-20 channel between `sobya-1` and `osmosis-1`, with a functioning relayer on both directions. A channel on only one chain is not enough; both channel ends and both clients must be healthy.

After the channel is proven:

1. Register SOBYA chain metadata and the relevant asset metadata in the Cosmos Chain Registry, including the IBC channel pair.
2. Ensure a supported wallet can add SOBYA and sign the required transfers.
3. Submit/verify the corresponding Osmosis asset configuration. The Osmosis assetlist automation detects registered assets with IBC connections; frontend appearance still depends on metadata and transfer validation.
4. Verify deposit and withdrawal from the Osmosis interface with a small test amount before enabling general use.

An unverified asset may be available with the frontend's unverified-assets setting enabled. Verified/default visibility has separate liquidity and market-depth requirements.

## Independent signer and relayer execution runbook

The latest read-only Mainnet probe observed `AllowedClients=["*"]`, `send_enabled=true`, and `receive_enabled=true`. Therefore the live client allow-list does not require a governance change to create a `07-tendermint` client, and the native transfer module is not disabled. This does not create any IBC state: the same probe observed zero clients, zero external open connections, and zero transfer channels.

### Roles and keys

- **Independent transaction signer:** a normal SOBYA account with enough native `asobya` for transaction fees. It signs ordinary IBC create-client, connection-handshake, channel-handshake, and (later) test-transfer transactions. It is not a validator key and does not need validator consensus privileges.
- **Osmosis-side signer:** an account able to submit the matching IBC handshake messages on Osmosis and pay its fees. This can be a separately controlled operations account.
- **Hermes relayer:** a continuously running process with RPC access to both chains and funded relayer accounts. It relays client updates, connection/channel handshake messages where configured, packets, acknowledgements, and timeout proofs. It must never hold validator consensus keys.
- **Validators:** continue normal consensus and include valid transactions in blocks. No validator needs to run Hermes or disclose validator keys. A transaction cannot bypass consensus.

### Ordered execution gates

### Hermes v1 execution command (after signer/configuration gates)

The Hermes v1 CLI supports creating the complete path in one command. After both chain entries, trusted endpoints, and dedicated funded signer keys have been configured and validated in the local Hermes config, the operator command is:

```bash
hermes config validate
hermes health-check
hermes create channel \
  --a-chain sobya-1 \
  --b-chain osmosis-1 \
  --a-port transfer \
  --b-port transfer \
  --new-client-connection
```

This command is **state-changing**: it submits the client, connection, and channel handshake transactions to both networks and consumes fees from the configured relayer accounts. Do not run it from CI, a public runner, or a machine containing validator consensus keys. Run it only from the controlled relayer host after reviewing the current live client/connection/channel state and confirming there is no existing equivalent path. The command must not be retried blindly after a partial failure; query both chains first and resume the existing handshake instead of creating duplicate clients/connections.

After the command reports success, query both chains and verify that the channel ends are OPEN, both ports are `transfer`, ordering is UNORDERED, version is `ics20-1`, and the counterparty channel/connection/client identifiers match. Then start the persistent packet relayer:

```bash
hermes start
```

Keep the relayer process supervised and monitor its logs, client expiry/frozen status, packet commitments, acknowledgements, and timeouts. `hermes start` is required for ongoing packet delivery; creating the channel does not itself relay future transfers.

Hermes documentation for the exact CLI workflow: [Path setup](https://hermes.informal.systems/documentation/commands/path-setup/index.html), [channel creation](https://hermes.informal.systems/documentation/commands/path-setup/channels.html), and [handshake relaying](https://hermes.informal.systems/documentation/commands/relaying/handshakes.html).

1. Collect and verify trusted SOBYA and Osmosis CometBFT RPC endpoints, REST/gRPC endpoints supported by the chosen Hermes release, chain IDs (`sobya-1` and `osmosis-1`), genesis hashes, current heights, and chain timing/unbonding parameters. Do not guess endpoints or trusting periods.
2. Provision a dedicated operations signer on each chain. Fund only the estimated transaction and relayer fees. Keep seed phrases and private keys outside the repository, CI logs, chat, and relayer configuration committed to Git.
3. Configure a mutually reachable Hermes instance with both chain IDs, RPC endpoints, account key names, address prefixes, gas settings, and chain-specific trusting-period settings. Pin and record the Hermes release used; validate the configuration before starting it.
4. Create a Tendermint light client for the counterparty on each chain (client type `07-tendermint`). Verify both clients are active and their latest heights advance. Stop if either client is frozen, expired, or cannot verify headers.
5. Complete the connection handshake on both chains (INIT, TRY, ACK, CONFIRM) and verify both connection ends are `OPEN` and reference the intended counterparty clients.
6. Complete the channel handshake on port `transfer` on both chains using unordered ordering and version `ics20-1`. Verify both channel ends are `OPEN`, their connection hops reference the new connection, and the counterparty port/channel identifiers match.
7. Start Hermes packet relaying and verify client updates, packet commitments, acknowledgements, and relayer health in both directions. Keep the relayer online; IBC does not relay packets by itself.
8. Only after all previous gates pass, submit a separately approved low-value native `asobya` transfer to a controlled Osmosis address. Verify voucher denom, acknowledgement, balances, return transfer, voucher burn, and fee-adjusted reconciliation.
9. Only after a successful round trip, publish the channel identifiers and asset metadata, then separately evaluate a real quote-asset liquidity route. IBC channel creation alone does not create a swap market.

### Stop conditions and authority boundary

- If the live `AllowedClients` excludes `07-tendermint`, stop and request the configured IBC parameter/governance authority to update it; do not attempt to bypass the restriction.
- If the independent signer cannot submit ordinary IBC messages because of an account-level or chain-level authorization rule, identify the exact authority required before proceeding. This is distinct from asking validators to operate the relayer.
- Do not use validator consensus keys for transaction signing or relaying. Do not disable transfer safety checks, change consensus settings, upgrade the chain, or move DEX/SUSD reserve assets as part of this procedure.
- No production transaction is authorized by this document. Each Mainnet handshake and test transfer requires an explicit operator-approved execution window and a reviewed transaction plan.

## Liquidity and market access

IBC transports assets; it does not create a trading market. For SOBY to be swappable into USDC, USDT, ATOM, OSMO, or another asset on Osmosis, there must be a usable route and real quote-side liquidity at every conversion step.

### Non-negotiable constraint: reuse existing SOBYA assets

The project objective is to avoid a new capital deposit and evaluate reuse of the existing SOBYA DEX assets. This does **not** mean the same token units can simultaneously remain in the SOBYA pool and fund an independent Osmosis pool.

There are only three honest designs:

1. **Reallocate a portion of existing WSOBY/SUSD:** withdraw a measured amount from the current SOBYA pool or another verified project-controlled balance, transfer it through the appropriate IBC path, and use it on Osmosis. This avoids a new deposit but reduces the source pool's depth by the amount moved. No withdrawal or transfer is authorized by this document.
2. **Cross-chain intent / solver route:** keep the SOBYA pool intact and let a solver execute the SOBY↔SUSD leg against the existing SOBYA DEX while settling the user's other-chain asset on Osmosis. This preserves the source pool, but the solver must have inventory or a committed counterparty/market-maker to pay the destination asset before or while the source leg settles. It is not a zero-liquidity design; it relocates inventory and introduces solver, settlement, pricing, timeout, and counterparty risks.
3. **Use SUSD as the Osmosis quote asset:** transfer existing SUSD through the ERC-20 IBC middleware (after live token-pair and deployed-bytecode checks) and pair it with SOBY on Osmosis. This can create a SOBY/SUSD market using existing project assets, but it does not by itself make SUSD redeemable for USDC/USDT. A separate SUSD↔USDC/USDT route with real external quote liquidity or a legally and operationally enforceable redemption facility is still required.

Do not describe the existing 70,000 USD custody certificate as on-chain USDC liquidity or as freely redeemable collateral. The certificate supports the stated SUSD reserve claim; it is not itself a transferable quote asset on Osmosis.

### Mandatory pre-move accounting

Before choosing design 1 or 3, obtain fresh on-chain values and reconcile:

- SOBYA DEX pair reserves, LP total supply, and the project's actual LP token balance/ownership.
- WSOBY and SUSD contract balances held by the pool, vault, and project-controlled accounts.
- SUSD total supply, vault debt, escrowed collateral, and the reserve/custody terms applicable to circulating SUSD.
- The exact proposed transfer amount, expected IBC voucher denom, fees, and remaining SOBYA DEX reserves/depth after withdrawal.

Show the before/after reserve ratios and price impact for representative trades. Never assume the historical wallet reserve or old pool balances are still available. Never withdraw from the existing DEX pool or move reserve-backed SUSD without a separate impact and solvency calculation **and explicit user approval**.

### Decision gate

The implementation must first complete the native SOBY IBC channel and round-trip. Then test the selected quote-asset route on a local two-chain environment. Only after the route, escrow accounting, and return path are proven should a small, explicitly approved mainnet test be planned. A channel, asset listing, or voucher alone is not evidence of a live swap market.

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

## SOBYA two-chain regression tests

`sobya/app/ibc_native_soby_roundtrip_test.go` exercises native `asobya` send, voucher receipt, return transfer, and voucher burn across two in-process SOBYA applications using standard ICS-20. This is the primary regression test for the native SOBY objective and does not require WSOBY/SUSD ERC-20 token-pair registrations or the EVM ICS-20 precompile.

`sobya/app/ibc_external_erc20_roundtrip_test.go` separately exercises optional ERC-20 middleware fixtures labelled WSOBY and SUSD. These fixtures are not the deployed WSOBY or vault-controlled SUSD production bytecode and do not establish live-mainnet compatibility.

The targeted CI command runs both paths:

```bash
cd sobya
go test -tags=test -mod=readonly ./app -run '^TestSOBYA(NativeSOBY|ExternalERC20)IBCRoundTrip$' -count=1 -v
```

## Mainnet/operator work

These steps cannot be completed by a repository commit alone:

- Verify the live native IBC transfer module parameters and the SOBYA-side client, connection, and transfer channel.
- Have the network operators establish and maintain the matching Osmosis client, connection, channel, and relayer in both directions.
- Verify packet acknowledgements, timeout/refund behavior, and a low-value native `asobya` round trip before public use.
- Publish the chain/asset registry metadata and validate wallet deposit/withdraw flows.
- Query `x/erc20` parameters, token-pair state, and EVM precompile parameters only if WSOBY or SUSD transfers are separately being enabled.
- Approve any liquidity allocation only after reviewing live balances, LP ownership, pool reserves, SUSD supply, and vault collateral. No existing DEX liquidity or reserve-backed SUSD is to be moved without a separate impact and solvency review.

## Version and security gate

The repository currently pins Cosmos EVM v0.6.0. Cosmos EVM v0.6.6 includes an ERC-20 IBC refund-reconversion fix and is documented upstream as a state-breaking coordinated upgrade. Do not change the dependency version as an isolated code edit. Review the complete release notes, migration path, SDK/CometBFT compatibility, and validator coordination before deciding on an upgrade.

## Completion criteria

The native SOBY integration is complete only when a real, low-value `asobya` transfer succeeds from SOBYA to Osmosis and back, voucher/source balances reconcile, Osmosis can route a swap into at least one external quote asset, and deposit/withdraw work from a supported wallet and Osmosis UI. WSOBY and SUSD transfers are separate optional milestones and must preserve their own token-pair, escrow, and supply invariants.

A successful build, a configured precompile, an open channel, or an asset-listing PR alone is not completion.

## Osmosis counterparty endpoint baseline

For initial read-only preflight and handshake planning, the official Osmosis endpoint directory currently documents:

- Mainnet chain ID: `osmosis-1`.
- RPC: `https://rpc.osmosis.zone`.
- REST/LCD: `https://lcd.osmosis.zone`.
- gRPC: `grpc.osmosis.zone:443`.

These public endpoints are rate-limited (currently documented at 5 requests per second per IP) and expose recent blocks. They are suitable for initial integration checks, not a substitute for a controlled, reliable relayer endpoint. Before production relaying, independently verify endpoint health, TLS, chain ID, current height, genesis hash, and the relayer's ability to maintain WebSocket subscriptions. Prefer infrastructure under the operator's control or an appropriately provisioned endpoint for sustained relayer service.

The matching Osmosis-side IBC client, connection, and `transfer` channel must be verified independently; a SOBYA-side connection alone is not a bilateral connection. No endpoint value in this document authorizes broadcasting transactions or changing Mainnet state.
