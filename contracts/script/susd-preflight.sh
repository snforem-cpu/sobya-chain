#!/usr/bin/env bash
set -euo pipefail

# Read-only SUSD mainnet preflight. This script never signs or broadcasts transactions.
: "${SOBYA_RPC:?Set SOBYA_RPC to the SOBYA EVM RPC URL}"
: "${SUSD_ADMIN_ADDRESS:?Set SUSD_ADMIN_ADDRESS to the public wallet address}"

EXPECTED_CHAIN_ID=357812033857
WSOBY="${SUSD_WSOBY_ADDRESS:-0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c}"
FACTORY="${SUSD_FACTORY_ADDRESS:-0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e}"
ORACLE="${SUSD_TWAP_ORACLE_ADDRESS:-0xb76Aa2fe9459aEF38EB31D687c13D80bCf4716A4}"
ROUTER="${SUSD_ROUTER_ADDRESS:-0x9F3B4AeFbCb937227Dac641Bf7b9e8b42d6CA23D}"

command -v cast >/dev/null 2>&1 || { echo "ERROR: Foundry cast is required." >&2; exit 1; }

echo "SOBYA SUSD READ-ONLY PREFLIGHT"
echo "No private key is read. No transaction is signed or broadcast."
chain_id="$(cast chain-id --rpc-url "$SOBYA_RPC")"
[[ "$chain_id" == "$EXPECTED_CHAIN_ID" ]] || { echo "ERROR: expected chain $EXPECTED_CHAIN_ID, received $chain_id" >&2; exit 1; }
echo "Chain ID: $chain_id (OK)"
echo "Block: $(cast block-number --rpc-url "$SOBYA_RPC")"
echo "Admin wallet: configured (address withheld from logs)"
echo "Native SOBY balance (wei): $(cast balance "$SUSD_ADMIN_ADDRESS" --rpc-url "$SOBYA_RPC")"

check_code() {
  local label="$1" address="$2" code
  code="$(cast code "$address" --rpc-url "$SOBYA_RPC")"
  [[ "$code" != "0x" && -n "$code" ]] || { echo "ERROR: no bytecode at $label $address" >&2; exit 1; }
  echo "$label bytecode: present"
}
check_code WSOBY "$WSOBY"
check_code Factory "$FACTORY"
check_code TWAP_Oracle "$ORACLE"
check_code Router "$ROUTER"

decimals="$(cast call "$WSOBY" 'decimals()(uint8)' --rpc-url "$SOBYA_RPC")"
[[ "$decimals" == "18" ]] || { echo "ERROR: WSOBY decimals expected 18, received $decimals" >&2; exit 1; }
echo "WSOBY decimals: $decimals (OK)"

oracle_factory="$(cast call "$ORACLE" 'factory()(address)' --rpc-url "$SOBYA_RPC")"
router_factory="$(cast call "$ROUTER" 'factory()(address)' --rpc-url "$SOBYA_RPC")"
router_wsoby="$(cast call "$ROUTER" 'wrappedSoby()(address)' --rpc-url "$SOBYA_RPC")"
same_address() { [[ "${1,,}" == "${2,,}" ]]; }
same_address "$oracle_factory" "$FACTORY" || { echo "ERROR: TWAP Oracle factory mismatch: $oracle_factory" >&2; exit 1; }
same_address "$router_factory" "$FACTORY" || { echo "ERROR: Router factory mismatch: $router_factory" >&2; exit 1; }
same_address "$router_wsoby" "$WSOBY" || { echo "ERROR: Router WSOBY mismatch: $router_wsoby" >&2; exit 1; }
echo "TWAP Oracle factory: $oracle_factory (OK)"
echo "Router factory: $router_factory (OK)"
echo "Router WSOBY: $router_wsoby (OK)"
echo "PREFLIGHT PASSED: read-only checks only. This does not authorize deployment or prove solvency."
