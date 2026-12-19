![SOBYA official logo](assets/logo/sobya-coin-128.png)

# SOBYA Chain

**SOBYA Mainnet is live and publicly accessible.** The production CometBFT network uses chain ID `sobya-1`; the EVM network uses chain ID `357812033857` (`0x534f425941`). The native asset is SOBY (`asobya`, 18 decimals). The public EVM JSON-RPC, CometBFT RPC, REST API and explorer endpoints are listed below.

## Connect to SOBYA Mainnet

### Independent Validator Endpoints — NodeSafe

The following community endpoints are provided by NodeSafe, an independent validator on the SOBYA network. They are operated by an external validator and are not the official SOBYA project domain or infrastructure exclusively operated by the SOBYA core team.

| Service | NodeSafe community endpoint |
|---|---|
| EVM JSON-RPC (MetaMask, EVM wallets and dApps) | `https://sobya-evm-rpc.nodesafe-dapp.xyz` |
| CometBFT RPC (consensus and node queries) | `https://sobya-rpc.nodesafe-dapp.xyz` |
| CometBFT RPC (BonyNode independent validator) | `https://sobya-rpc.bonynode.online` |
| REST API | `https://sobya-api.nodesafe-dapp.xyz` |
| NodeSafe block explorer | `https://explorer.nodesafe-app.xyz/sobya` |

Use the EVM JSON-RPC endpoint for MetaMask. CometBFT RPC and REST are different protocols and must not be entered as an EVM wallet RPC. NodeSafe and BonyNode are independent validator operators; their listed endpoints are external community services, not official SOBYA project infrastructure. BonyNode's listed service here is its CometBFT RPC; its EVM JSON-RPC service is not listed as enabled. Endpoint availability is managed by each independent operator and may vary. For official SOBYA project information and the official SOBYA explorer, use the links published on the SOBYA website.

## Network identity and native token

- Network name: **SOBYA Mainnet**
- CometBFT chain ID: `sobya-1`
- EVM chain ID: `357812033857`
- Display symbol: `SOBY`
- Base denomination: `asobya`
- Precision: 18 decimals (1 SOBY = 10^18 asobya)
- Maximum native supply: 1,000,000,000 SOBY
- Automatic inflation: disabled under the network's token rules
- Transaction-fee distribution: 50% Treasury, 30% Validators, 20% Community

The values `777777` and `777778` are reserved for local development and CI fixtures only. They are not SOBYA Mainnet identifiers.

## EVM compatibility

SOBYA Mainnet includes the Cosmos EVM execution environment. The public EVM JSON-RPC supports compatible wallets and applications, including Ethereum JSON-RPC methods, signed EVM transactions, native SOBY transfers, smart-contract execution and ERC-20 interactions supported by the deployed network version. Use EVM chain ID `357812033857`; do not use the local CI chain ID.

EVM access is distinct from optional ecosystem features such as IBC routes, third-party wallet listings, token bridges, and individual dApp deployments. Those features must be described according to their own deployment and verification status and do not determine whether the live EVM network is operational.

## SOBYA Proof Suite

The repository includes the published SOBYA Proof Suite:
1. [SOBYA Proof](https://snforem-cpu.github.io/sobya-chain/proof-suite/) — on-chain proof for files and documents.
2. [SOBYA Invoice Proof](https://snforem-cpu.github.io/sobya-chain/proof-suite/) — proof records for commercial invoices.
3. [SOBYA Verify API](https://snforem-cpu.github.io/sobya-chain/proof-suite/verify-api/) — automated verification API for websites and applications.

The former SOBYA Certificate service has been removed and is not part of the current suite.

## SOBYA DEX and other applications

The [SOBYA DEX](https://snforem-cpu.github.io/sobya-chain/dex/) is live on SOBYA Mainnet. Its WSOBY/SUSD liquidity pool is funded, and swaps have been successfully executed in both directions. Users can connect a wallet to obtain live quotes, swap tokens, add or remove liquidity, and wrap or unwrap SOBY. The DEX is non-custodial; users approve each transaction in their own wallet. See [DEX contracts and pool details](dex/README.md).

The [SOBYA Auto Exchange](https://snforem-cpu.github.io/sobya-chain/auto-exchange/) provides the project's exchange workflow and live SOBY price source. [SOBYA Tokenomics Studio](https://snforem-cpu.github.io/sobya-chain/tokenomics-studio/) is a browser-based planning tool.

## SUSD reserve and monetary framework

SUSD is SOBYA's dollar-denominated stable unit, with a published **1:1 reference value**. SOBYA's reserve disclosure records **USD 70,000 in cash custody** under certificate **SH-2026-SOBYA-051**, designated to support **70,000 SUSD**. The certificate details, custodian information, stated insurance coverage and verification route are published on the [official SUSD reserve page](https://snforem-cpu.github.io/sobya-chain/reserve/).

The USD 70,000 SafeHaven cash reserve is the institutional monetary backing designated for 70,000 SUSD at a 1:1 reference value. It works alongside the on-chain WSOBY collateral controls and the funded WSOBY/SUSD DEX market as part of SOBYA's integrated SUSD framework. See the [official reserve statement](https://snforem-cpu.github.io/sobya-chain/reserve/) and [SUSD architecture and policy documents](contracts/).

## Validator participation

SOBYA Mainnet is already running. Additional independent validators can join the existing network through the live-chain validator creation process; they do not participate in a new genesis ceremony and must not create a replacement genesis. Read [Validator Onboarding](docs/validator-support/ONBOARDING.md) and confirm the current binary, sync state, staking parameters, self-delegation requirement, fees and peer details with the project before submitting a live-chain transaction.

Each operator generates and retains their own account, node and validator signing keys. Never send mnemonics, private keys, keyring directories, `priv_validator_key.json`, or `node_key.json` to the project.

## Development and CI

The repository also contains local development networks, automated tests, CI fixtures and tooling. Those environments are isolated from SOBYA Mainnet. A test that uses chain ID `777777` or `777778` is a local test fixture, not a statement that the live network is experimental or unpublished. GitHub Actions runners are temporary build/test machines and are not the production validator host.

## Separate service status

Some optional repository tools and administrative services have their own deployment or security gates. For example, the off-chain validator-support MVP is not the live validator protocol. The SOBYA DEX is a separate application on the live mainnet; its current operating status and pool details are documented in [dex/README.md](dex/README.md). These service-specific details must not be conflated with the operational status of SOBYA Mainnet or its EVM.

## Security

Never commit or share mnemonics, private keys, keyring directories, `priv_validator_key.json`, or `node_key.json`. Each operator generates and retains their own keys. Use only verified release binaries and official network endpoints.
