#!/usr/bin/env bash
# Read-only TLS/HTTP2 and gRPC reflection probe. Never signs or broadcasts.
set -uo pipefail
command -v grpcurl >/dev/null 2>&1 || { echo "FAIL: grpcurl is required" >&2; exit 2; }

probe() {
  local name="$1" address="$2" output
  echo "===== $name ====="
  if output="$(grpcurl -max-time 12 "$address" list 2>&1)"; then
    echo "GRPC_REACHABLE=true REFLECTION=enabled"
    echo "$output" | sed -n '1,20p'
    local latest node_config
    if latest="$(grpcurl -max-time 12 -d '{}' "$address" cosmos.base.tendermint.v1beta1.Service/GetLatestBlock 2>&1)"; then
      echo "GRPC_LATEST_BLOCK=$(jq -c '{height:(.block.header.height // .sdk_block.header.height // .block_id.height // empty)}' <<<"$latest" 2>/dev/null)"
    else
      echo "GRPC_LATEST_BLOCK_QUERY_UNAVAILABLE=$latest"
    fi
    if node_config="$(grpcurl -max-time 12 -d '{}' "$address" cosmos.base.node.v1beta1.Service/Config 2>&1)"; then
      echo "GRPC_NODE_CONFIG=$(jq -c '.config // .' <<<"$node_config" 2>/dev/null)"
    else
      echo "GRPC_NODE_CONFIG_QUERY_UNAVAILABLE=$node_config"
    fi
    return 0
  fi
  if grep -Eiq 'server does not support the reflection API|reflection.*not.*supported|unknown service.*reflection' <<<"$output"; then
    echo "GRPC_REACHABLE=true REFLECTION=disabled"
    echo "INFO: the gRPC server responded; reflection is disabled, so service discovery cannot be confirmed by list."
    return 0
  fi
  echo "GRPC_REACHABLE=false ERROR=$output"
  return 1
}

failed=0
probe "SOBYA BonyNode" "sobya-grpc.bonynode.online:443" || failed=1
probe "SOBYA NodeSafe" "sobya-grpc.nodesafe-dapp.xyz:443" || failed=1
probe "Osmosis" "grpc.osmosis.zone:443" || failed=1
if (( failed != 0 )); then
  echo "RESULT: one or more gRPC endpoints failed transport/reflection probing." >&2
  exit 1
fi
echo "RESULT: all configured gRPC endpoints responded; no chain state was changed."
