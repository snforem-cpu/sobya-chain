#!/usr/bin/env bash
# Read-only native SOBY ICS-20 readiness probe. Never broadcasts transactions.
set -euo pipefail

required=(SOBYA_RPC_URL SOBYA_REST_URL)
for name in "${required[@]}"; do
  if [[ -z "${!name:-}" ]]; then
    echo "FAIL: missing required environment variable $name" >&2
    exit 2
  fi
done

EXPECTED_COSMOS_CHAIN_ID="${SOBYA_CHAIN_ID:-sobya-1}"
SOBYA_BASE_DENOM="${SOBYA_BASE_DENOM:-asobya}"
for tool in curl jq; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: required command not found: $tool" >&2
    exit 2
  }
done

rpc_get() {
  curl --fail --silent --show-error --max-time 15 "${SOBYA_RPC_URL%/}/$1"
}
rest_get() {
  curl --fail --silent --show-error --max-time 15 "${SOBYA_REST_URL%/}/$1"
}

echo "== SOBYA node identity =="
status="$(rpc_get status)"
chain_id="$(jq -r '.result.node_info.network // empty' <<<"$status")"
height="$(jq -r '.result.sync_info.latest_block_height // "0"' <<<"$status")"
[[ "$chain_id" == "$EXPECTED_COSMOS_CHAIN_ID" ]] || {
  echo "FAIL: Cosmos chain ID '$chain_id' != '$EXPECTED_COSMOS_CHAIN_ID'" >&2
  exit 1
}
[[ "$height" =~ ^[0-9]+$ ]] && (( height > 0 )) || {
  echo "FAIL: invalid latest CometBFT height '$height'" >&2
  exit 1
}
echo "PASS: chain=$chain_id height=$height"

echo "== Native SOBY ICS-20 path =="
echo "INFO: native $SOBYA_BASE_DENOM transfer uses the standard ICS-20 bank path."
echo "INFO: WSOBY/SUSD ERC-20 token-pair registration is not required for native SOBY."

clients="$(rest_get ibc/core/client/v1/client_states)"
connections="$(rest_get ibc/core/connection/v1/connections)"
channels="$(rest_get ibc/core/channel/v1/channels)"

client_count="$(jq -r '(.client_states // .identified_clients // []) | length' <<<"$clients")"
connection_count="$(jq -r '(.connections // []) | length' <<<"$connections")"
open_external_connection_ids="$(jq -c '[.connections[]? | select(.state == "STATE_OPEN" and .id != "connection-localhost") | .id]' <<<"$connections")"
open_external_connections="$(jq -r 'length' <<<"$open_external_connection_ids")"
channel_count="$(jq -r '(.channels // []) | length' <<<"$channels")"
open_transfer_channels="$(jq -r --argjson open_ids "$open_external_connection_ids" '
  [
    .channels[]?
    | select(.state == "STATE_OPEN" and .port_id == "transfer")
    | select(any(.connection_hops[]?; . as $hop | ($open_ids | index($hop)) != null))
  ] | length
' <<<"$channels")"

echo "INFO: clients=$client_count connections=$connection_count open_external_connections=$open_external_connections channels=$channel_count open_transfer_channels=$open_transfer_channels"

if (( client_count == 0 || open_external_connections == 0 || open_transfer_channels == 0 )); then
  echo "BLOCKER: no complete external native ICS-20 transfer path is visible on SOBYA." >&2
  echo "RESULT: NOT READY. Read-only checks found blockers; no chain state was changed."
  exit 1
fi

echo "RESULT: SOBYA-side native ICS-20 preflight passed. This does not prove the Osmosis counterparty, a working relayer, an Osmosis asset listing, or a successful round-trip."
