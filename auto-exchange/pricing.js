const PRICE_SCALE = 10n ** 18n;

export function parsePriceAtomic(value) {
  const s = String(value ?? "").trim();
  if (!/^\d+(?:\.\d{1,18})?$/.test(s)) throw new TypeError("price must have up to 18 decimal places");
  const [whole, fraction = ""] = s.split(".");
  const result = BigInt(whole) * PRICE_SCALE + BigInt((fraction + "0".repeat(18)).slice(0, 18));
  if (result <= 0n) throw new TypeError("price must be positive");
  return result;
}

export function formatPriceAtomic(value) {
  const n = BigInt(value);
  return String(n / PRICE_SCALE) + "." + String(n % PRICE_SCALE).padStart(18, "0").replace(/0+$/, "");
}

/**
 * Compatibility hook retained for the settlement workers.
 * Confirmed trades update order status and balances only; the exchange rate
 * remains fixed until an operator changes it through the manual price workflow.
 */
export function applyConfirmedPriceChange({ ledger, settlementConfirmed }) {
  if (!ledger || (!Array.isArray(ledger.quotes) && !Array.isArray(ledger.returnQuotes))) {
    throw new TypeError("ledger quote collections are required");
  }
  if (settlementConfirmed !== true) throw new Error("price can change only after confirmed settlement");
  return ledger;
}
