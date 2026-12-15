#!/usr/bin/env bash
# Read-only two-chain IBC endpoint preflight. Never signs or broadcasts transactions.
set -euo pipefail

SOBYA_RPC_URL="${SOBYA_RPC_URL:-https://sobya-rpc.nodesafe-dapp.xyz}"
SOBYA_REST_URL="${SOBYA_REST_URL:-https://sobya-api.nodesafe-dapp.xyz}"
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

probe_chain() {
  local name="$1" rpc="$2" rest="$3" expected="$4"
  echo "== $name endpoint identity =="
  local status chain height catching
  status="$(get_json "${rpc%/}/status")"
  chain="$(jq -r '.result.node_info.network // empty' <<<"$status")"
  height="$(jq -r '.result.sync_info.latest_block_height // "0"' <<<"$status")"
  catching="$(jq -r '.result.sync_info.catching_up // true' <<<"$status")"
  [[ "$chain" == "$expected" ]] || { echo "FAIL: $name chain ID '$chain' != '$expected'" >&2; return 1; }
  [[ "$height" =~ ^[0-9]+$ ]] && (( height > 0 )) || { echo "FAIL: $name invalid height '$height'" >&2; return 1; }
  if [[ "$catching" == "false" ]]; then
    echo "PASS: $name chain=$chain height=$height catching_up=false"
  else
    # A lagging public RPC can still answer read-only parameter/state queries.
    # Keep the preflight diagnostic useful, but never treat it as safe for a
    # client update or handshake until an independently verified synced RPC is used.
    echo "WARN: $name RPC reports catching_up=$catching; endpoint identity is valid, but do not use this RPC for IBC handshakes until synced." >&2
  fi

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
  echo "BLOCKED: endpoints and module parameters are reachable, but SOBYA has no complete external IBC transfer path yet."
  echo "No chain state was changed. No transaction was signed or broadcast."
  exit 0
fi
echo "PASS: SOBYA has client/connection/channel objects; verify their counterparty IDs and OPEN state on both chains before use."
