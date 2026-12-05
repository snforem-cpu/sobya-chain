const DEFAULT_RPC_URL = "https://sobya-evm-rpc.nodesafe-dapp.xyz";
export const SOBYA_MARKET_ORACLE = "0xc86e97b3e9f4f69be7382e0f1579598b3e2eda8e";
export const SOBYA_MARKET_PAIR = "0xf540aa9f2231d30168f2684ca22586d84ebaf2f1";
const WSOBY = "0x9669a3d516b3423d90f1ce81eacf0b363369e09c";
const SUSD = "0xf111e9ffd085fc5bf678bc3200e531b956a6d363";
const SOBYA_CHAIN_ID = 357812033857;
const PAIR_SELECTOR = "0xa8aa1b31";
const SOBY_SELECTOR = "0xc2595136";
const SUSD_SELECTOR = "0xc9257775";
const SOBY_IN_SUSD_SELECTOR = "0xaf1fe645";
const MIN_TWAP_SECONDS = 30 * 60;
const MAX_TWAP_SECONDS = 2 * 60 * 60;

function formatWad(value) {
  const n = BigInt(value);
  const fraction = (n % (10n ** 18n)).toString().padStart(18, "0").replace(/0+$/, "");
  return (n / (10n ** 18n)).toString() + (fraction ? "." + fraction : "");
}

/**
 * Reads the deployed SOBYMarketOracle TWAP. The contract itself validates the
 * canonical WSOBY/SUSD pair, minimum reserves, and its 30m–2h observation window.
 * SUSD has a published 1:1 USD reference supported by SOBYA's SafeHaven cash reserve.
 * This function reads the live SOBY/SUSD DEX exchange rate, not the reserve custody balance.
 */
export async function readLiveDexPrice({ rpcUrl = DEFAULT_RPC_URL, fetchImpl = fetch } = {}) {
  async function rpc(method, params) {
    const response = await fetchImpl(rpcUrl, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params })
    });
    if (!response || !response.ok) throw new Error("SOBYA RPC request failed");
    const payload = await response.json();
    if (payload.error) throw new Error("SOBYA RPC " + method + " failed: " + String(payload.error.message || "unknown error"));
    if (typeof payload.result !== "string") throw new Error("SOBYA RPC returned an invalid " + method + " result");
    return payload.result;
  }
  const chainId = BigInt(await rpc("eth_chainId", []));
  if (chainId !== BigInt(SOBYA_CHAIN_ID)) throw new Error("SOBYA RPC chain ID mismatch");
  async function oracleAddress(selector) {
    const result = await rpc("eth_call", [{ to: SOBYA_MARKET_ORACLE, data: selector }, "latest"]);
    if (!/^0x[0-9a-fA-F]{64}$/.test(result)) throw new Error("SOBYA market oracle returned a malformed address");
    return "0x" + result.slice(-40).toLowerCase();
  }
  const [pair, soby, susd] = await Promise.all([
    oracleAddress(PAIR_SELECTOR), oracleAddress(SOBY_SELECTOR), oracleAddress(SUSD_SELECTOR)
  ]);
  if (pair !== SOBYA_MARKET_PAIR || soby !== WSOBY || susd !== SUSD) {
    throw new Error("SOBYA market oracle binding mismatch: pair=" + pair + ", soby=" + soby + ", susd=" + susd);
  }
  const encoded = await rpc("eth_call", [{ to: SOBYA_MARKET_ORACLE, data: SOBY_IN_SUSD_SELECTOR }, "latest"]);
  if (!/^0x[0-9a-fA-F]{128}$/.test(encoded)) throw new Error("SOBYA DEX market oracle returned malformed TWAP data");
  const priceWad = BigInt("0x" + encoded.slice(2, 66));
  const elapsedSeconds = Number(BigInt("0x" + encoded.slice(66, 130)));
  if (priceWad <= 0n) throw new Error("SOBYA DEX TWAP price is zero");
  if (!Number.isSafeInteger(elapsedSeconds) || elapsedSeconds < MIN_TWAP_SECONDS || elapsedSeconds > MAX_TWAP_SECONDS) {
    throw new Error("SOBYA DEX TWAP observation is outside its 30-minute to 2-hour validity window");
  }
  return {
    price: formatWad(priceWad),
    priceSource: "SOBYA DEX TWAP",
    pricePair: SOBYA_MARKET_PAIR,
    marketOracle: SOBYA_MARKET_ORACLE,
    twapSeconds: elapsedSeconds,
    chainId: SOBYA_CHAIN_ID,
    updatedAt: new Date().toISOString(),
    quoteUnit: "SUSD"
  };
}
