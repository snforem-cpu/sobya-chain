import { parsePriceAtomic } from "./pricing.js";

const DEFAULT_API = "https://sobya-buy-api.snforem.workers.dev";

/**
 * Reads the SOBYA operator-configured fixed quote rate from the project's own
 * Auto Exchange API. This is not a market feed and never queries DEX, oracle,
 * RPC, or TWAP data.
 */
export async function readManualPrice({
  apiBase = DEFAULT_API,
  fetchImpl = fetch
} = {}) {
  const response = await fetchImpl(apiBase + "/v1/price", {
    headers: { accept: "application/json" },
    cache: "no-store"
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(data.error || "Could not read the configured Auto Exchange price");
  }
  if (data.pricingMode !== "manual" || typeof data.price !== "string") {
    throw new Error("Auto Exchange API did not return a manually configured fixed price");
  }
  parsePriceAtomic(data.price);
  return data.price;
}
