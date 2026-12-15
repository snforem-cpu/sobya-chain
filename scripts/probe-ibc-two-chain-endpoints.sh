#!/usr/bin/env bash
# Read-only two-chain IBC endpoint preflight. Never signs or broadcasts transactions.
set -euo pipefail

SOBYA_ENDPOINT_PAIRS="${SOBYA_ENDPOINT_PAIRS:-https://sobya-rpc.nodesafe-dapp.xyz|https://sobya-api.nodesafe-dapp.xyz,https://sobya-rpc.bonynode.online|https://sobya-api.bonynode.online,https://sobya-rpc.nodesafe-app.xyz|https://sobya-api.nodesafe-app.xyz}"
OSMOSIS_RPC_URL="${OSMOSIS_RPC_URL:-https://rpc.osmosis.zone}"
OSMOSIS_REST_URL="${OSMOSIS_REST_URL:-https://lcd.osmosis.zone}"
SOBYA_CHAIN_ID="${SOBYA_CHAIN_ID:-sobya-1}"
OSMOSIS_CHAIN_ID="${OSMOSIS_CHAIN_ID:-osmosis-1}"

for tool in curl jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: missing $tool" >&2; exit 2; }
done

get_json() {
  local url="$1"
  curl --fail --silent --show-error --location --max-time 25 "$url"
}

select_sobya_endpoint() {
  local pair rpc rest status chain height catching tx_index
  echo "== SOBYA endpoint discovery (read-only) =="
  IFS=',' read -r -a pairs <<< "$SOBYA_ENDPOINT_PAIRS"
  for pair in "${pairs[@]}"; do
    rpc="${pair%%|*}"
    rest="${pair#*|}"
    if [[ "$rpc" == "$rest" || "$pair" != *"|"* ]]; then
      echo "SKIP: malformed RPC|REST endpoint pair: $pair" >&2
      continue
    fi
    echo "CHECK: $rpc"
    if ! status="$(get_json "${rpc%/}/status" 2>/dev/null)"; then
      echo "UNAVAILABLE: $rpc" >&2
      continue
    fi
    chain="$(jq -r '.result.node_info.network // empty' <<<"$status")"
    height="$(jq -r '.result.sync_info.latest_block_height // "0"' <<<"$status")"
    catching="$(jq -r 'if (.result.sync_info | has("catching_up")) then (.result.sync_info.catching_up | tostring) else "unknown" end' <<<"$status")"
  tx_index="$(jq -r '.result.node_info.other.tx_index // "unknown"' <<<"$status")"
    tx_index="$(jq -r '.result.node_info.other.tx_index // "unknown"' <<<"$status")"
    if [[ "$chain" != "$SOBYA_CHAIN_ID" ]]; then
      echo "REJECT: unexpected chain ID '$chain' at $rpc" >&2
      continue
    fi
    if [[ ! "$height" =~ ^[0-9]+$ ]] || (( height == 0 )) || [[ "$catching" != "false" ]]; then
      echo "REJECT: $rpc is not synchronized (height=$height catching_up=$catching)" >&2
      continue
    fi
    if [[ "$tx_index" != "on" ]]; then
      echo "REJECT: $rpc does not expose transaction indexing required by Hermes (tx_index=$tx_index)" >&2
      continue
    fi
    if ! rest_block="$(get_json "${rest%/}/cosmos/base/tendermint/v1beta1/blocks/latest" 2>/dev/null)"; then
      echo "REJECT: REST latest-block endpoint unavailable: $rest" >&2
      continue
    fi
    rest_height="$(jq -r '.block.header.height // .sdk_block.header.height // empty' <<<"$rest_block")"
    if [[ ! "$rest_height" =~ ^[0-9]+$ ]]; then
      echo "REJECT: REST returned an invalid latest block height '$rest_height': $rest" >&2
      continue
    fi
    height_delta=$(( rest_height - height ))
    (( height_delta < 0 )) && height_delta=$(( -height_delta ))
    if (( height_delta > 2 )); then
      echo "REJECT: RPC/REST height gap is $height_delta blocks (RPC=$height REST=$rest_height)" >&2
      continue
    fi
    echo "PASS: RPC/REST heights agree within $height_delta block(s) (RPC=$height REST=$rest_height)"
    if ! get_json "${rest%/}/ibc/core/client/v1/params" >/dev/null 2>&1; then
      echo "REJECT: REST endpoint unavailable or missing IBC client params: $rest" >&2
      continue
    fi
    SOBYA_RPC_URL="$rpc"
    SOBYA_REST_URL="$rest"
    echo "SELECTED: chain=$chain height=$height catching_up=false tx_index=on rpc=$SOBYA_RPC_URL rest=$SOBYA_REST_URL"
    return 0
  done
  echo "BLOCKED: no configured SOBYA RPC/REST pair is both reachable, chain-ID verified, and synchronized." >&2
  return 1
}

probe_chain() {
  local name="$1" rpc="$2" rest="$3" expected="$4"
  echo "== $name endpoint identity =="
  local status chain height catching tx_index rest_block rest_height height_delta
  status="$(get_json "${rpc%/}/status")"
  chain="$(jq -r '.result.node_info.network // empty' <<<"$status")"
  height="$(jq -r '.result.sync_info.latest_block_height // "0"' <<<"$status")"
  catching="$(jq -r 'if (.result.sync_info | has("catching_up")) then (.result.sync_info.catching_up | tostring) else "unknown" end' <<<"$status")"
  tx_index="$(jq -r '.result.node_info.other.tx_index // "unknown"' <<<"$status")"
  [[ "$chain" == "$expected" ]] || { echo "FAIL: $name chain ID '$chain' != '$expected'" >&2; return 1; }
  [[ "$height" =~ ^[0-9]+$ ]] && (( height > 0 )) || { echo "FAIL: $name invalid height '$height'" >&2; return 1; }
  [[ "$catching" == "false" ]] || {
    echo "BLOCKED: $name RPC reports catching_up=$catching; a synced endpoint is required before IBC client updates or handshakes." >&2
    return 1
  }
  echo "PASS: $name chain=$chain height=$height catching_up=false tx_index=$tx_index"
  [[ "$tx_index" == "on" ]] || { echo "FAIL: $name RPC transaction indexing is not enabled (tx_index=$tx_index)" >&2; return 1; }
  rest_block="$(get_json "${rest%/}/cosmos/base/tendermint/v1beta1/blocks/latest")"
  rest_height="$(jq -r '.block.header.height // .sdk_block.header.height // empty' <<<"$rest_block")"
  [[ "$rest_height" =~ ^[0-9]+$ ]] || { echo "FAIL: $name REST returned invalid latest height '$rest_height'" >&2; return 1; }
  height_delta=$(( rest_height - height ))
  (( height_delta < 0 )) && height_delta=$(( -height_delta ))
  (( height_delta <= 2 )) || { echo "FAIL: $name RPC/REST height gap is $height_delta blocks (RPC=$height REST=$rest_height)" >&2; return 1; }
  echo "PASS: $name RPC/REST heights agree within $height_delta block(s)"

  echo "== $name IBC module parameters =="
  local client_params transfer_params allowed send receive
  client_params="$(get_json "${rest%/}/ibc/core/client/v1/params")"
  transfer_params="$(get_json "${rest%/}/ibc/apps/transfer/v1/params")"
  allowed="$(jq -c '.params.allowed_clients // .params.allowedClients // []' <<<"$client_params")"
  if ! jq -e --argjson allowed "$allowed" '($allowed | index("*") != null) or ($allowed | index("07-tendermint") != null)' >/dev/null <<<"{}"; then
    echo "FAIL: $name AllowedClients does not permit 07-tendermint: $allowed" >&2
    return 1
  fi
  send="$(jq -r '.params.send_enabled // .params.sendEnabled // "unknown"' <<<"$transfer_params")"
  receive="$(jq -r '.params.receive_enabled // .params.receiveEnabled // "unknown"' <<<"$transfer_params")"
  [[ "$send" == "true" && "$receive" == "true" ]] || {
    echo "FAIL: $name ICS-20 send/receive are not both enabled (send=$send receive=$receive)" >&2
    return 1
  }
  echo "PASS: $name allows 07-tendermint; ICS-20 send_enabled=$send receive_enabled=$receive"
}

select_sobya_endpoint
probe_chain "SOBYA" "$SOBYA_RPC_URL" "$SOBYA_REST_URL" "$SOBYA_CHAIN_ID"
probe_chain "Osmosis" "$OSMOSIS_RPC_URL" "$OSMOSIS_REST_URL" "$OSMOSIS_CHAIN_ID"

echo "== Existing SOBYA path state (diagnostic only) =="
clients="$(get_json "${SOBYA_REST_URL%/}/ibc/core/client/v1/client_states")"
connections="$(get_json "${SOBYA_REST_URL%/}/ibc/core/connection/v1/connections")"
channels="$(get_json "${SOBYA_REST_URL%/}/ibc/core/channel/v1/channels")"
client_count="$(jq -r '(.client_states // .identified_clients // []) | length' <<<"$clients")"
open_external="$(jq -r '[.connections[]? | select(.state == "STATE_OPEN" and .id != "connection-localhost")] | length' <<<"$connections")"
open_transfer="$(jq -r '[.channels[]? | select(.state == "STATE_OPEN" and .port_id == "transfer")] | length' <<<"$channels")"
echo "INFO: SOBYA clients=$client_count open_external_connections=$open_external open_transfer_channels=$open_transfer"
if (( client_count == 0 || open_external == 0 || open_transfer == 0 )); then
  echo "BLOCKED: synchronized endpoints are available, but SOBYA has no complete external IBC transfer path yet."
  echo "No chain state was changed. No transaction was signed or broadcast."
  exit 0
fi
echo "PASS: SOBYA has client/connection/channel objects; verify their counterparty IDs and OPEN state on both chains before use."
