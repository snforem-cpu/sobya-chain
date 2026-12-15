#!/usr/bin/env bash
# Read-only provider diagnostics for SOBYA and Osmosis. Never signs or broadcasts.
set -uo pipefail

for tool in curl jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: missing $tool" >&2; exit 2; }
done

probe_pair() {
  local name="$1" rpc="$2" rest="$3" expected="$4"
  echo
  echo "===== $name ====="
  local status chain height catching latest_time rpc_block netinfo peers rest_block rest_height rest_hash rpc_hash
  if ! status="$(curl -fsSL --max-time 20 "${rpc%/}/status" 2>&1)"; then
    echo "RPC_UNAVAILABLE: $rpc :: $status"
    return 0
  fi
  chain="$(jq -r '.result.node_info.network // empty' <<<"$status" 2>/dev/null)"
  height="$(jq -r '.result.sync_info.latest_block_height // "0"' <<<"$status" 2>/dev/null)"
  catching="$(jq -r 'if (.result.sync_info | has("catching_up")) then (.result.sync_info.catching_up | tostring) else "unknown" end' <<<"$status" 2>/dev/null)"
  latest_time="$(jq -r '.result.sync_info.latest_block_time // empty' <<<"$status" 2>/dev/null)"
  tx_index="$(jq -r '.result.node_info.other.tx_index // "unknown"' <<<"$status" 2>/dev/null)"
  echo "RPC=$rpc"
  echo "CHAIN_ID=$chain EXPECTED=$expected"
  echo "RPC_HEIGHT=$height CATCHING_UP=$catching TX_INDEX=$tx_index LATEST_BLOCK_TIME=$latest_time"
  if [[ "$chain" != "$expected" ]]; then echo "IDENTITY_MISMATCH"; fi

  if netinfo="$(curl -fsSL --max-time 20 "${rpc%/}/net_info" 2>&1)"; then
    peers="$(jq -r '.result.n_peers // "unknown"' <<<"$netinfo" 2>/dev/null)"
    echo "PEER_COUNT=$peers"
  else
    echo "NET_INFO_UNAVAILABLE=$netinfo"
  fi

  if rpc_block="$(curl -fsSL --max-time 20 "${rpc%/}/block" 2>&1)"; then
    rpc_hash="$(jq -r '.result.block_id.hash // empty' <<<"$rpc_block" 2>/dev/null)"
    echo "RPC_BLOCK_HEIGHT=$(jq -r '.result.block.header.height // empty' <<<"$rpc_block" 2>/dev/null) RPC_BLOCK_HASH=$rpc_hash"
  else
    echo "RPC_BLOCK_UNAVAILABLE=$rpc_block"
    rpc_hash=""
  fi

  if rest_block="$(curl -fsSL --max-time 20 "${rest%/}/cosmos/base/tendermint/v1beta1/blocks/latest" 2>&1)"; then
    rest_height="$(jq -r '.block.header.height // .sdk_block.header.height // .block.header.height // empty' <<<"$rest_block" 2>/dev/null)"
    rest_hash="$(jq -r '.block_id.hash // .blockId.hash // empty' <<<"$rest_block" 2>/dev/null)"
    echo "REST=$rest REST_HEIGHT=$rest_height REST_BLOCK_HASH=$rest_hash"
    if [[ -n "$height" && -n "$rest_height" ]]; then
      if [[ "$height" == "$rest_height" ]]; then echo "RPC_REST_HEIGHT_MATCH=true"; else echo "RPC_REST_HEIGHT_MATCH=false"; fi
    fi
    if [[ -n "$rpc_hash" && -n "$rest_hash" ]]; then
      rest_hash_hex="$(printf '%s' "$rest_hash" | base64 -d 2>/dev/null | od -An -tx1 | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')"
      if [[ -n "$rest_hash_hex" && "${rpc_hash^^}" == "$rest_hash_hex" ]]; then echo "RPC_REST_HASH_MATCH=true"; else echo "RPC_REST_HASH_MATCH=false (REST hash is base64; RPC hash is hex)"; fi
    fi
  else
    echo "REST_BLOCK_UNAVAILABLE=$rest_block"
  fi

  local params transfer clients connections channels
  if params="$(curl -fsSL --max-time 20 "${rest%/}/ibc/core/client/v1/params" 2>&1)"; then
    echo "IBC_ALLOWED_CLIENTS=$(jq -c '.params.allowed_clients // .params.allowedClients // []' <<<"$params" 2>/dev/null)"
  else echo "IBC_CLIENT_PARAMS_UNAVAILABLE=$params"; fi
  if transfer="$(curl -fsSL --max-time 20 "${rest%/}/ibc/apps/transfer/v1/params" 2>&1)"; then
    echo "ICS20_SEND=$(jq -r '.params.send_enabled // .params.sendEnabled // "unknown"' <<<"$transfer" 2>/dev/null) ICS20_RECEIVE=$(jq -r '.params.receive_enabled // .params.receiveEnabled // "unknown"' <<<"$transfer" 2>/dev/null)"
  else echo "ICS20_PARAMS_UNAVAILABLE=$transfer"; fi
  if clients="$(curl -fsSL --max-time 20 "${rest%/}/ibc/core/client/v1/client_states" 2>&1)"; then
    echo "IBC_CLIENT_COUNT=$(jq -r '(.client_states // .identified_clients // []) | length' <<<"$clients" 2>/dev/null)"
  else echo "IBC_CLIENT_STATES_UNAVAILABLE=$clients"; fi
  if connections="$(curl -fsSL --max-time 20 "${rest%/}/ibc/core/connection/v1/connections" 2>&1)"; then
    echo "IBC_CONNECTIONS=$(jq -c '[.connections[]? | {id,state,client_id}]' <<<"$connections" 2>/dev/null)"
  else echo "IBC_CONNECTIONS_UNAVAILABLE=$connections"; fi
  if channels="$(curl -fsSL --max-time 20 "${rest%/}/ibc/core/channel/v1/channels" 2>&1)"; then
    echo "IBC_CHANNELS=$(jq -c '[.channels[]? | {state,port_id,channel_id,connection_hops}]' <<<"$channels" 2>/dev/null)"
  else echo "IBC_CHANNELS_UNAVAILABLE=$channels"; fi

  local staking consensus node_config
  if staking="$(curl -fsSL --max-time 20 "${rest%/}/cosmos/staking/v1beta1/params" 2>&1)"; then
    echo "STAKING_UNBONDING_TIME=$(jq -r '.params.unbonding_time // "unknown"' <<<"$staking" 2>/dev/null) STAKING_BOND_DENOM=$(jq -r '.params.bond_denom // "unknown"' <<<"$staking" 2>/dev/null)"
  else echo "STAKING_PARAMS_UNAVAILABLE=$staking"; fi
  if consensus="$(curl -fsSL --max-time 20 "${rest%/}/cosmos/consensus/v1/params" 2>&1)"; then
    echo "CONSENSUS_PARAMS=$(jq -c '.params // {}' <<<"$consensus" 2>/dev/null)"
  else echo "CONSENSUS_PARAMS_UNAVAILABLE=$consensus"; fi
  if node_config="$(curl -fsSL --max-time 20 "${rest%/}/cosmos/base/node/v1beta1/config" 2>&1)"; then
    echo "NODE_CONFIG=$(jq -c '.config // {}' <<<"$node_config" 2>/dev/null)"
  else echo "NODE_CONFIG_UNAVAILABLE=$node_config"; fi

  if [[ "$catching" == "false" && "$chain" == "$expected" ]]; then
    echo "RPC_SYNC_FLAG=PASS"
  else
    echo "RPC_SYNC_FLAG=NOT_CONFIRMED (no endpoint will be auto-selected)"
  fi
}

probe_pair "SOBYA / NodeSafe" "https://sobya-rpc.nodesafe-dapp.xyz" "https://sobya-api.nodesafe-dapp.xyz" "sobya-1"
probe_pair "SOBYA / BonyNode" "https://sobya-rpc.bonynode.online" "https://sobya-api.bonynode.online" "sobya-1"
probe_pair "OSMOSIS" "https://rpc.osmosis.zone" "https://lcd.osmosis.zone" "osmosis-1"

echo
echo "DIAGNOSTIC_COMPLETE: read-only only; no transactions signed or broadcast; no chain state changed."
