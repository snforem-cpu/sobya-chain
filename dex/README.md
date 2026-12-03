# SOBYA DEX

Public self-custody DEX interface for SOBYA Mainnet.

## Mainnet connection

- Network: SOBYA Mainnet
- EVM chain ID: `357812033857`
- Native asset: SOBY (`asobya`, 18 decimals)
- EVM JSON-RPC: https://sobya-evm-rpc.nodesafe-dapp.xyz
- Explorer: https://explorer.nodesafe-app.xyz/sobya

## Published contracts

The deployment configuration records these contract addresses as verified:

- Factory: `0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e`
- Router: `0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D`
- WSOBY: `0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c`
- Oracle: `0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4`

The public UI uses the current NodeSafe `nodesafe-dapp.xyz` EVM endpoint. The deployed WSOBY/SUSD pair is `0xf540aa9f2231D30168F2684ca22586D84EbaF2F1`.

## Current operating state

**LIVE · SWAPS ENABLED**

- SOBYA DEX is operational on SOBYA Mainnet.
- The WSOBY/SUSD liquidity pool is deployed and funded.
- Swaps have been successfully executed in both directions.
- Users can request live quotes, swap supported tokens, add or remove liquidity, and wrap or unwrap native SOBY.
- Every transaction is non-custodial and must be reviewed and approved in the connected wallet.

## Active liquidity pool

| Field | Value |
|---|---|
| Pair | WSOBY / SUSD |
| Pair contract | `0xf540aa9f2231D30168F2684ca22586D84EbaF2F1` |
| WSOBY | `0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c` |
| SUSD | `0xf111e9FFd085fC5Bf678Bc3200E531B956A6D363` |
| Factory | `0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e` |
| Router | `0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D` |

Pool reserves and swap quotes are dynamic on-chain values. Check the live DEX interface before each transaction. SUSD is SOBYA’s dollar-denominated protocol stable unit. Its supply is managed by the collateralized vault through controlled issuance, debt limits, repayment and liquidation; the WSOBY/SUSD TWAP reports the live pair rate used by SOBYA applications.

## Using the DEX

1. Connect MetaMask to SOBYA Mainnet (EVM chain ID `357812033857`).
2. Select the tokens and amount; review the live quote, route, slippage and minimum received.
3. Approve the token allowance when requested, then review and sign the swap in your wallet.
4. For liquidity, review the pair and amounts before adding or removing LP tokens.

No network genesis change is required to use the DEX.
