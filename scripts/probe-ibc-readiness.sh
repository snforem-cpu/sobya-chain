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
catching_up="$(jq -r 'if (.result.sync_info | has("catching_up")) then (.result.sync_info.catching_up | tostring) else "unknown" end' <<<"$status")"
[[ "$chain_id" == "$EXPECTED_COSMOS_CHAIN_ID" ]] || {
  echo "FAIL: Cosmos chain ID '$chain_id' != '$EXPECTED_COSMOS_CHAIN_ID'" >&2
  exit 1
}
[[ "$height" =~ ^[0-9]+$ ]] && (( height > 0 )) || {
  echo "FAIL: invalid latest CometBFT height '$height'" >&2
  exit 1
}
sync_blocker=false
if [[ "$catching_up" != "false" ]]; then
  echo "BLOCKER: SOBYA RPC reports catching_up=$catching_up; do not use it for IBC client updates or handshakes." >&2
  echo "INFO: continuing read-only module/state queries so this diagnostic can identify additional blockers."
  sync_blocker=true
else
  echo "PASS: chain=$chain_id height=$height catching_up=false"
fi

echo "== Native SOBY ICS-20 path =="
echo "INFO: native $SOBYA_BASE_DENOM transfer uses the standard ICS-20 bank path."
echo "INFO: WSOBY/SUSD ERC-20 token-pair registration is not required for native SOBY."

clients="$(rest_get ibc/core/client/v1/client_states)"
client_params="$(rest_get ibc/core/client/v1/params)"
transfer_params="$(rest_get ibc/apps/transfer/v1/params)"
connections="$(rest_get ibc/core/connection/v1/connections)"
channels="$(rest_get ibc/core/channel/v1/channels)"

allowed_clients="$(jq -c '.params.allowed_clients // .params.allowedClients // []' <<<"$client_params")"
if jq -e --argjson allowed "$allowed_clients" '($allowed | index("*") != null) or ($allowed | index("07-tendermint") != null)' >/dev/null <<<"{}"; then
  echo "PASS: 07-tendermint clients are permitted by live AllowedClients=$allowed_clients"
else
  echo "BLOCKER: live AllowedClients does not include 07-tendermint (or wildcard): $allowed_clients" >&2
  echo "INFO: this requires the configured IBC governance authority to update client parameters; validators do not need to operate the relayer."
fi

send_enabled="$(jq -r '.params.send_enabled // .params.sendEnabled // "unknown"' <<<"$transfer_params")"
receive_enabled="$(jq -r '.params.receive_enabled // .params.receiveEnabled // "unknown"' <<<"$transfer_params")"
echo "INFO: transfer module send_enabled=$send_enabled receive_enabled=$receive_enabled"
if [[ "$send_enabled" == "false" || "$receive_enabled" == "false" ]]; then
  echo "BLOCKER: native ICS-20 transfer is disabled by live transfer module parameters." >&2
fi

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

if [[ "$sync_blocker" == "true" ]]; then
  echo "RESULT: NOT READY. IBC parameters/state were queried read-only, but the selected SOBYA RPC reports catching_up=$catching_up. Do not create/update clients or open connections/channels until a synchronized Cosmos RPC is verified."
  exit 1
fi

echo "RESULT: SOBYA-side native ICS-20 preflight passed. This does not prove the Osmosis counterparty, a working relayer, an Osmosis asset listing, or a successful round-trip."
