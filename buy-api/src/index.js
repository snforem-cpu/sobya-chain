import { calculateDynamicPrice } from "./pricing.js";

const json = (body, status = 200, origin = "*") => new Response(JSON.stringify(body), {
  status,
  headers: {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
    "access-control-allow-origin": origin,
    "access-control-allow-methods": "GET,POST,OPTIONS",
    "access-control-allow-headers": "content-type,authorization",
    "vary": "Origin",
  },
});

function validAddress(value) {
  return typeof value === "string" && /^0x[0-9a-fA-F]{40}$/.test(value);
}

async function getPriceSnapshot(db) {
  const state = await db.prepare(
    "SELECT reference_price_usd, current_price_usd, initial_inventory_soby, available_inventory_soby, updated_at FROM pricing_state WHERE id = 1"
  ).first();
  if (!state) throw new Error("pricing_state_missing");

  const policy = await db.prepare(
    "SELECT baseline_demand_24h, inventory_weight, demand_weight, upward_smoothing, downward_smoothing, floor_price_usd FROM pricing_policy WHERE id = 1"
  ).first();

  // Only orders whose full payout lifecycle is complete count as purchases.
  // Pending, confirming, verified-but-not-paid, failed and refunded orders
  // are deliberately excluded from demand.
  const now = Math.floor(Date.now() / 1000);
  const demand = await db.prepare(`
    SELECT
      COALESCE(SUM(CASE WHEN o.updated_at >= ? THEN CAST(q.soby_amount_wei AS REAL) / 1000000000000000000 ELSE 0 END), 0) AS demand_24h,
      COALESCE(SUM(CASE WHEN o.updated_at >= ? THEN CAST(q.soby_amount_wei AS REAL) / 1000000000000000000 ELSE 0 END), 0) AS demand_7d,
      COALESCE(SUM(CASE WHEN o.updated_at >= ? THEN 1 ELSE 0 END), 0) AS purchases_24h
    FROM orders o
    INNER JOIN quotes q ON q.id = o.quote_id
    WHERE o.status = 'paid' AND o.updated_at >= ?
  `).bind(now - 86400, now - 604800, now - 86400, now - 604800).first();

  const completePolicy = policy && [
    policy.baseline_demand_24h, policy.inventory_weight, policy.demand_weight,
    policy.upward_smoothing, policy.downward_smoothing, policy.floor_price_usd,
  ].every(value => value !== null && value !== undefined && Number.isFinite(Number(value)));

  let priceUsd = Number(state.current_price_usd);
  let dynamicPricingEnabled = false;
  if (completePolicy) {
    priceUsd = calculateDynamicPrice({
      referencePriceUsd: Number(state.reference_price_usd),
      previousPriceUsd: Number(state.current_price_usd),
      availableInventory: Number(state.available_inventory_soby),
      initialInventory: Number(state.initial_inventory_soby),
      verifiedDemand24h: Number(demand?.demand_24h || 0),
      baselineDemand24h: Number(policy.baseline_demand_24h),
      inventoryWeight: Number(policy.inventory_weight),
      demandWeight: Number(policy.demand_weight),
      upwardSmoothing: Number(policy.upward_smoothing),
      downwardSmoothing: Number(policy.downward_smoothing),
      floorPriceUsd: Number(policy.floor_price_usd),
    });
    dynamicPricingEnabled = true;
  }

  if (!Number.isFinite(priceUsd) || priceUsd <= 0) throw new Error("invalid_price_state");
  return {
    priceUsd,
    currency: "USD",
    unit: "SOBY",
    referencePriceUsd: Number(state.reference_price_usd),
    availableInventorySoby: Number(state.available_inventory_soby),
    initialInventorySoby: Number(state.initial_inventory_soby),
    verifiedDemand24hSoby: Number(demand?.demand_24h || 0),
    verifiedDemand7dSoby: Number(demand?.demand_7d || 0),
    verifiedPurchases24h: Number(demand?.purchases_24h || 0),
    dynamicPricingEnabled,
    priceStatus: dynamicPricingEnabled ? "live_calculated" : "opening_price_policy_pending",
    updatedAt: Number(state.updated_at),
  };
}


const DEX_CONFIG = {
  chainId: 357812033857,
  rpcUrl: "https://sobya-evm-rpc.nodesafe-dapp.xyz",
  factory: "0x35f59c1Bb30e1FA29020294cB02Bd770D6e3fa8e",
  wsoby: "0x9669a3d516B3423d90F1Ce81eAcF0B363369E09c".toLowerCase(),
  susd: "0xf111e9FFd085fC5Bf678Bc3200E531B956A6D363".toLowerCase(),
  primaryPair: "0xf540aa9f2231D30168F2684ca22586D84EbaF2F1".toLowerCase(),
  swapTopic: "0xd78ad95fa46c994b6551d0da85fc275fe613ce37657fb8d5e3d130840159d822",
};
const DEX_SELECTORS = {
  allPairsLength: "0x574f2ba3",
  allPairs: "0x1e3dd18b",
  token0: "0x0dfe1681",
  token1: "0xd21220a7",
  getReserves: "0x0902f1ac",
  symbol: "0x95d89b41",
  decimals: "0x313ce567",
};
const hexQuantity = value => "0x" + BigInt(value).toString(16);
const hexWord = value => BigInt(value).toString(16).padStart(64, "0");
function wordAt(data, index = 0) {
  const start = 2 + index * 64;
  const word = data.slice(start, start + 64);
  if (word.length !== 64) throw new Error("invalid_abi_response");
  return BigInt("0x" + word);
}
function addressAt(data, index = 0) {
  return "0x" + data.slice(2 + index * 64 + 24, 2 + index * 64 + 64).toLowerCase();
}
function decodeAbiString(data) {
  const decodeHex = hex => new TextDecoder().decode(Uint8Array.from(hex.match(/.{2}/g) || [], x => parseInt(x, 16)));
  try {
    const offset = Number(wordAt(data, 0));
    if (!Number.isSafeInteger(offset) || offset < 32 || offset > 4096) throw new Error("not_dynamic_string");
    const length = Number(BigInt("0x" + data.slice(2 + offset * 2, 2 + offset * 2 + 64)));
    if (!Number.isSafeInteger(length) || length < 0 || length > 256) throw new Error("invalid_string_length");
    const bytes = data.slice(2 + offset * 2 + 64, 2 + offset * 2 + 64 + length * 2);
    if (bytes.length !== length * 2) throw new Error("truncated_string");
    return decodeHex(bytes);
  } catch {
    return decodeHex(data.slice(2, 66).replace(/(00)+$/, ""));
  }
}
async function dexRpc(env, method, params) {
  const response = await fetch(env.DEX_RPC_URL || DEX_CONFIG.rpcUrl, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
  });
  if (!response.ok) throw new Error("dex_rpc_http_" + response.status);
  const payload = await response.json();
  if (payload.error) throw new Error("dex_rpc_" + (payload.error.message || "request_failed"));
  return payload.result;
}
async function dexCall(env, address, data, block = "latest") {
  return dexRpc(env, "eth_call", [{ to: address, data }, block]);
}
async function dexTokenMeta(env, address) {
  const [symbolData, decimalsData] = await Promise.all([
    dexCall(env, address, DEX_SELECTORS.symbol),
    dexCall(env, address, DEX_SELECTORS.decimals),
  ]);
  const decimals = Number(wordAt(decimalsData));
  if (!Number.isInteger(decimals) || decimals < 0 || decimals > 36) throw new Error("invalid_token_decimals");
  return { address, symbol: decodeAbiString(symbolData), decimals };
}
function ratioString(reserve0, reserve1, decimals0, decimals1) {
  if (reserve0 === 0n) return null;
  const numerator = reserve1 * (10n ** BigInt(decimals0 + 18));
  const denominator = reserve0 * (10n ** BigInt(decimals1));
  return decimalString(numerator / denominator, 18);
}
function decimalString(raw, decimals) {
  const value = BigInt(raw);
  const negative = value < 0n;
  const absolute = negative ? -value : value;
  const base = 10n ** BigInt(decimals);
  const whole = absolute / base;
  const fraction = (absolute % base).toString().padStart(decimals, "0").replace(/0+$/, "");
  return (negative ? "-" : "") + whole.toString() + (fraction ? "." + fraction : "");
}
async function dexBlockTimestamp(env, blockNumber) {
  const block = await dexRpc(env, "eth_getBlockByNumber", [hexQuantity(blockNumber), false]);
  if (!block?.timestamp) throw new Error("dex_block_unavailable");
  return Number(BigInt(block.timestamp));
}
async function dexFindStartBlock(env, latestBlock, cutoff) {
  let low = 0, high = latestBlock;
  while (low < high) {
    const middle = Math.floor((low + high) / 2);
    if (await dexBlockTimestamp(env, middle) < cutoff) low = middle + 1;
    else high = middle;
  }
  return low;
}
async function dexVolume24h(env, pair, token0, token1, latestBlock, latestTimestamp) {
  const startBlock = await dexFindStartBlock(env, latestBlock, latestTimestamp - 86400);
  const span = latestBlock - startBlock + 1;
  if (span > 20000) throw new Error("dex_24h_scan_range_exceeds_safe_limit");
  let total = 0n, trades = 0;
  const chunk = 1500;
  for (let from = startBlock; from <= latestBlock; from += chunk) {
    const to = Math.min(latestBlock, from + chunk - 1);
    const logs = await dexRpc(env, "eth_getLogs", [{
      address: pair,
      fromBlock: hexQuantity(from),
      toBlock: hexQuantity(to),
      topics: [DEX_CONFIG.swapTopic],
    }]);
    for (const log of logs || []) {
      const data = log.data || "0x";
      const amount0In = wordAt(data, 0), amount1In = wordAt(data, 1);
      const amount0Out = wordAt(data, 2), amount1Out = wordAt(data, 3);
      if (token0 === DEX_CONFIG.susd) total += amount0In + amount0Out;
      else if (token1 === DEX_CONFIG.susd) total += amount1In + amount1Out;
      trades++;
    }
  }
  const susdIs0 = token0 === DEX_CONFIG.susd;
  const susdMeta = await dexTokenMeta(env, DEX_CONFIG.susd);
  return {
    window: "rolling_24h",
    startBlock,
    endBlock: latestBlock,
    quoteToken: "SUSD",
    quoteTokenAddress: DEX_CONFIG.susd,
    volume: decimalString(total, susdMeta.decimals),
    trades,
    methodology: "Sum of the SUSD-side input and output amount in each on-chain Swap event; each event counted once.",
    complete: true,
  };
}
async function buildDexMarketSnapshot(env, includeVolume = true) {
  const networkId = BigInt(await dexRpc(env, "eth_chainId", []));
  if (networkId !== BigInt(DEX_CONFIG.chainId)) throw new Error("dex_rpc_wrong_chain");
  const latestBlock = Number(BigInt(await dexRpc(env, "eth_blockNumber", [])));
  const latest = await dexRpc(env, "eth_getBlockByNumber", [hexQuantity(latestBlock), false]);
  const latestTimestamp = Number(BigInt(latest.timestamp));
  const pairCount = Number(wordAt(await dexCall(env, DEX_CONFIG.factory, DEX_SELECTORS.allPairsLength)));
  if (!Number.isSafeInteger(pairCount) || pairCount > 100) throw new Error("dex_pair_count_out_of_range");
  const pairs = [];
  for (let i = 0; i < pairCount; i++) {
    const pairAddress = addressAt(await dexCall(env, DEX_CONFIG.factory, DEX_SELECTORS.allPairs + hexWord(i)));
    const [token0Data, token1Data, reservesData] = await Promise.all([
      dexCall(env, pairAddress, DEX_SELECTORS.token0),
      dexCall(env, pairAddress, DEX_SELECTORS.token1),
      dexCall(env, pairAddress, DEX_SELECTORS.getReserves),
    ]);
    const token0 = addressAt(token0Data), token1 = addressAt(token1Data);
    const [meta0, meta1] = await Promise.all([dexTokenMeta(env, token0), dexTokenMeta(env, token1)]);
    const reserve0 = wordAt(reservesData, 0), reserve1 = wordAt(reservesData, 1);
    const price1Per0 = ratioString(reserve0, reserve1, meta0.decimals, meta1.decimals);
    pairs.push({
      address: pairAddress,
      token0: meta0,
      token1: meta1,
      reserves: {
        token0: decimalString(reserve0, meta0.decimals),
        token1: decimalString(reserve1, meta1.decimals),
      },
      spotPrice: { token1PerToken0: price1Per0, basis: "current_reserve_ratio" },
      liquidityStatus: reserve0 > 0n && reserve1 > 0n ? "funded" : "empty",
    });
  }
  const primary = pairs.find(pair => pair.address === DEX_CONFIG.primaryPair);
  if (!primary || ![primary.token0.address, primary.token1.address].includes(DEX_CONFIG.wsoby) ||
      ![primary.token0.address, primary.token1.address].includes(DEX_CONFIG.susd)) {
    throw new Error("dex_primary_pair_not_found_or_mismatched");
  }
  const wsobyIs0 = primary.token0.address === DEX_CONFIG.wsoby;
  const wsobyReserve = wsobyIs0 ? primary.reserves.token0 : primary.reserves.token1;
  const susdReserve = wsobyIs0 ? primary.reserves.token1 : primary.reserves.token0;
  const wsobyMeta = wsobyIs0 ? primary.token0 : primary.token1;
  const susdMeta = wsobyIs0 ? primary.token1 : primary.token0;
  const wsobyPrice = ratioString(
    BigInt(wsobyReserve.replace(".", "")) * (10n ** BigInt(wsobyMeta.decimals - (wsobyReserve.split(".")[1] || "").length)),
    BigInt(susdReserve.replace(".", "")) * (10n ** BigInt(susdMeta.decimals - (susdReserve.split(".")[1] || "").length)),
    0,
    0
  );
  let volume24h = null;
  if (includeVolume) volume24h = await dexVolume24h(env, primary.address, primary.token0.address, primary.token1.address, latestBlock, latestTimestamp);
  return {
    schemaVersion: "1.0.0",
    exchange: "SOBYA DEX",
    network: { name: "SOBYA Mainnet", chainId: DEX_CONFIG.chainId, nativeToken: "SOBY" },
    timestamp: latestTimestamp,
    blockNumber: latestBlock,
    factory: DEX_CONFIG.factory,
    tradingType: "spot",
    derivatives: { offered: false, openInterest: null },
    summary: {
      pairCount,
      activePairCount: pairs.filter(pair => pair.liquidityStatus === "funded").length,
      primaryMarket: "WSOBY/SUSD",
      wsobyPrice: { value: wsobyPrice, base: "WSOBY", quote: "SUSD", basis: "current_reserve_ratio" },
      volume24h,
    },
    pairs,
    dataSource: "SOBYA Mainnet JSON-RPC and SOBYA V2 Factory/Pair contracts",
  };
}
const dexJson = (body, status = 200, cacheSeconds = 15) => new Response(JSON.stringify(body), {
  status,
  headers: {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "public, max-age=" + cacheSeconds + ", s-maxage=" + cacheSeconds,
    "access-control-allow-origin": "*",
    "access-control-allow-methods": "GET,OPTIONS",
    "access-control-allow-headers": "content-type",
  },
});
async function handleDexApi(request, env, url) {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: {
    "access-control-allow-origin": "*",
    "access-control-allow-methods": "GET,OPTIONS",
    "access-control-allow-headers": "content-type",
    "access-control-max-age": "86400",
  }});
  if (request.method !== "GET") return dexJson({ error: "method_not_allowed" }, 405, 0);
  if (url.pathname === "/api/dex/v1/docs") {
    return dexJson({
      name: "SOBYA DEX Market Data API",
      version: "1.0.0",
      baseUrl: new URL(request.url).origin,
      endpoints: [
        { method: "GET", path: "/api/dex/v1/markets", description: "Live DEX market snapshot, registered pairs, reserve balances, reserve-ratio spot prices, and rolling 24-hour WSOBY/SUSD volume and swap count." },
        { method: "GET", path: "/api/dex/v1/pairs/{pairAddress}", description: "Details for a pair returned by the markets endpoint, including its token metadata, reserves, and spot price." },
        { method: "GET", path: "/api/dex/v1/health", description: "Read-only API and chain connectivity status." },
      ],
      notes: [
        "All endpoints are public and read-only; no wallet signatures or transaction submission are supported.",
        "Spot prices are current pool reserve ratios, not global or externally aggregated prices.",
        "SUSD volume is denominated in SUSD and must not be described as independently verified USD volume.",
        "The 24-hour volume sums the SUSD-side amount from each Swap event exactly once in the rolling 24-hour block-time window.",
        "Derivatives and open interest are not offered.",
        "Responses may be cached for up to 15 seconds. RPC scan failures return an error; no estimated volume is substituted.",
      ],
      responseFormat: "JSON",
    }, 200, 300);
  }
  if (url.pathname === "/api/dex/v1/health") {
    try {
      const chainId = Number(BigInt(await dexRpc(env, "eth_chainId", [])));
      const blockNumber = Number(BigInt(await dexRpc(env, "eth_blockNumber", [])));
      if (chainId !== DEX_CONFIG.chainId) return dexJson({ status: "error", error: "wrong_chain", chainId }, 503, 0);
      return dexJson({ service: "sobya-dex-market-api", status: "online", chainId, blockNumber, readOnly: true }, 200, 10);
    } catch (error) {
      return dexJson({ service: "sobya-dex-market-api", status: "unavailable", error: error?.message || "rpc_unavailable" }, 503, 0);
    }
  }
  if (url.pathname === "/api/dex/v1/markets") {
    try {
      return dexJson(await buildDexMarketSnapshot(env, true), 200, 15);
    } catch (error) {
      return dexJson({
        error: "market_data_unavailable",
        message: error?.message || "rpc_unavailable",
        estimatedDataUsed: false,
      }, 503, 0);
    }
  }
  const match = url.pathname.match(/^\/api\/dex\/v1\/pairs\/(0x[0-9a-fA-F]{40})$/);
  if (match) {
    try {
      const snapshot = await buildDexMarketSnapshot(env, true);
      const pair = snapshot.pairs.find(item => item.address.toLowerCase() === match[1].toLowerCase());
      if (!pair) return dexJson({ error: "pair_not_found" }, 404, 0);
      return dexJson({ ...pair, network: snapshot.network, timestamp: snapshot.timestamp, blockNumber: snapshot.blockNumber }, 200, 15);
    } catch (error) {
      return dexJson({ error: "pair_data_unavailable", message: error?.message || "rpc_unavailable", estimatedDataUsed: false }, 503, 0);
    }
  }
  return dexJson({ error: "not_found", documentation: "/api/dex/v1/docs" }, 404, 0);
}

export { wordAt, addressAt, decodeAbiString, decimalString, ratioString, buildDexMarketSnapshot };\n\nexport default {
  async fetch(request, env) {
    const origin = request.headers.get("Origin") || "";
    const allowed = env.ALLOWED_ORIGIN || "";
    const url = new URL(request.url);
    if (url.pathname.startsWith("/api/dex/v1")) return handleDexApi(request, env, url);
    if (request.method === "OPTIONS") {
      if (origin !== allowed) return json({ error: "origin_not_allowed" }, 403, allowed);
      return new Response(null, { status: 204, headers: {
        "access-control-allow-origin": allowed,
        "access-control-allow-methods": "GET,POST,OPTIONS",
        "access-control-allow-headers": "content-type,authorization",
        "vary": "Origin",
      }});
    }
    if (origin && origin !== allowed) return json({ error: "origin_not_allowed" }, 403, allowed);

    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET") {
      return json({
        service: "sobya-buy-api",
        status: "online",
        databaseConfigured: Boolean(env.DB),
        salesEnabled: env.SALE_ENABLED === "true",
        commerceReady: false,
        message: "Payment verification and payout are not enabled.",
      }, 200, allowed);
    }

    if (url.pathname === "/api/price" && request.method === "GET") {
      if (!env.DB) return json({
        error: "database_not_configured",
        message: "The SOBYA BUY D1 database binding is not configured.",
      }, 503, allowed);
      try {
        return json(await getPriceSnapshot(env.DB), 200, allowed);
      } catch (error) {
        // Do not expose database details or substitute a fabricated live price.
        return json({
          error: "price_unavailable",
          message: error?.message === "pricing_state_missing"
            ? "Apply the SOBYA BUY pricing database migrations first."
            : "The live price is temporarily unavailable.",
        }, 503, allowed);
      }
    }

    // Fail closed until payment verification, payout signing, operational
    // limits and end-to-end tests are configured.
    if (url.pathname.startsWith("/api/")) {
      return json({
        error: "commerce_not_configured",
        message: "SOBYA BUY is not accepting payments yet. Do not send funds.",
      }, 503, allowed);
    }
    return json({ error: "not_found" }, 404, allowed);
  },
};

export { validAddress, getPriceSnapshot };
