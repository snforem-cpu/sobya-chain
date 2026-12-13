#!/usr/bin/env bash
# Read-only SOBYA IBC/Osmosis readiness probe. This script never broadcasts transactions.
set -euo pipefail

required=(SOBYA_RPC_URL SOBYA_REST_URL SOBYA_EVM_RPC_URL SOBYA_GRPC_ADDR)
for name in "${required[@]}"; do
  if [[ -z "${!name:-}" ]]; then
    echo "FAIL: missing required environment variable $name" >&2
    exit 2
  fi
done

SOBYAD="${SOBYAD:-sobyad}"
ICS20_PRECOMPILE="0x0000000000000000000000000000000000000802"
EXPECTED_COSMOS_CHAIN_ID="${SOBYA_CHAIN_ID:-sobya-1}"
EXPECTED_EVM_CHAIN_ID="${SOBYA_EVM_CHAIN_ID:-357812033857}"
WSOBY_ADDRESS="${WSOBY_ADDRESS:-0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c}"
SUSD_ADDRESS="${SUSD_ADDRESS:-0xf111e9FFd085fC5Bf678Bc3200E531B956A6D363}"

for tool in curl jq; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: required command not found: $tool" >&2
    exit 2
  }
done
command -v "$SOBYAD" >/dev/null 2>&1 || {
  echo "FAIL: SOBYAD executable not found: $SOBYAD" >&2
  exit 2
}

rpc_get() {
  curl --fail --silent --show-error --max-time 15 "${SOBYA_RPC_URL%/}/$1"
}
rest_get() {
  curl --fail --silent --show-error --max-time 15 "${SOBYA_REST_URL%/}/$1"
}
json_rpc() {
  curl --fail --silent --show-error --max-time 15 "$SOBYA_EVM_RPC_URL" \
    -H 'content-type: application/json' --data "$1"
}
# Configure gRPC through the standard Cosmos client.toml instead of passing
# --grpc-addr to "query". SOBYA's generated Cobra query commands do not expose
# that flag as a query argument; client config is read by the root command.
QUERY_HOME="$(mktemp -d)"
mkdir -p "$QUERY_HOME/config"
cleanup_query_home() { rm -rf "$QUERY_HOME"; }
trap cleanup_query_home EXIT
cat >"$QUERY_HOME/config/client.toml" <<EOF
chain-id = "$EXPECTED_COSMOS_CHAIN_ID"
keyring-backend = "os"
output = "json"
node = "$SOBYA_RPC_URL"
broadcast-mode = "sync"
grpc-addr = "$SOBYA_GRPC_ADDR"
grpc-insecure = ${SOBYA_GRPC_INSECURE:-false}
EOF

query_cli() {
  # Output format is set in client.toml; this CLI build exposes no query flags.
  "$SOBYAD" --home "$QUERY_HOME" query "$@"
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

expected_evm_hex="$(printf '0x%x' "$EXPECTED_EVM_CHAIN_ID")"
evm_chain_response="$(json_rpc '{"jsonrpc":"2.0","method":"eth_chainId","params":[],"id":1}')"
evm_chain="$(jq -r '.result // empty' <<<"$evm_chain_response")"
[[ "${evm_chain,,}" == "${expected_evm_hex,,}" ]] || {
  echo "FAIL: EVM chain ID '$evm_chain' != '$expected_evm_hex'" >&2
  exit 1
}
echo "PASS: EVM chain ID=$evm_chain"

echo "== Live EVM precompile parameters =="
evm_params="$(query_cli evm params)"
jq -e --arg address "$ICS20_PRECOMPILE" '
  ((.params.active_static_precompiles // .params.activeStaticPrecompiles // [])
    | map(ascii_downcase)
    | index($address | ascii_downcase)) != null
' <<<"$evm_params" >/dev/null || {
  echo "BLOCKER: ICS-20 precompile is not listed in live EVM active_static_precompiles." >&2
  exit 1
}
echo "PASS: ICS-20 precompile is active at $ICS20_PRECOMPILE"

echo "== Live ERC-20 module parameters and token pairs =="
erc20_params="$(query_cli erc20 params)"
jq -e '.params.enable_erc20 == true or .params.enableErc20 == true' <<<"$erc20_params" >/dev/null || {
  echo "BLOCKER: x/erc20 global conversion is disabled." >&2
  exit 1
}
permissionless="$(jq -r '.params.permissionless_registration // .params.permissionlessRegistration // false' <<<"$erc20_params")"
echo "INFO: permissionless_registration=$permissionless (registration is not attempted)"

pairs="$(query_cli erc20 token-pairs)"
pair_ok() {
  local address="$1"
  jq -e --arg address "${address,,}" '
    (.token_pairs // .tokenPairs // [])
    | any(.[];
        ((.erc20_address // .erc20Address // "" | ascii_downcase) == $address)
        and (.enabled == true)
        and ((.contract_owner == "OWNER_EXTERNAL") or (.contract_owner == 2))
      )
  ' <<<"$pairs" >/dev/null
}
missing=0
for item in "WSOBY:$WSOBY_ADDRESS" "SUSD:$SUSD_ADDRESS"; do
  label="${item%%:*}"
  address="${item#*:}"
  if pair_ok "$address"; then
    echo "PASS: $label has an enabled OWNER_EXTERNAL token pair."
  else
    echo "BLOCKER: $label has no enabled OWNER_EXTERNAL token pair for $address." >&2
    missing=1
  fi
done

echo "== Live IBC state =="
clients="$(rest_get ibc/core/client/v1/client_states)"
connections="$(rest_get ibc/core/connection/v1/connections)"
channels="$(rest_get ibc/core/channel/v1/channels)"
client_count="$(jq -r '(.client_states // .identified_clients // []) | length' <<<"$clients")"
connection_count="$(jq -r '(.connections // []) | length' <<<"$connections")"
open_external_connections="$(jq -r '[.connections[]? | select(.state == "STATE_OPEN" and .id != "connection-localhost")] | length' <<<"$connections")"
channel_count="$(jq -r '(.channels // []) | length' <<<"$channels")"
open_transfer_channels="$(jq -r '[.channels[]? | select(.state == "STATE_OPEN" and .port_id == "transfer")] | length' <<<"$channels")"
echo "INFO: clients=$client_count connections=$connection_count open_external_connections=$open_external_connections channels=$channel_count open_transfer_channels=$open_transfer_channels"

if (( client_count == 0 || open_external_connections == 0 || open_transfer_channels == 0 )); then
  echo "BLOCKER: no complete external IBC transfer path is visible on SOBYA." >&2
  missing=1
fi

if (( missing != 0 )); then
  echo "RESULT: NOT READY. Read-only checks found blockers; no chain state was changed."
  exit 1
fi

echo "RESULT: SOBYA-side preflight passed. This does not prove an Osmosis counterparty, a working relayer, an Osmosis pool, or a successful round-trip."
