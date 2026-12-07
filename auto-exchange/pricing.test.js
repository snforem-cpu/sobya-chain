import test from "node:test";
import assert from "node:assert/strict";
import { applyConfirmedPriceChange, parsePriceAtomic, formatPriceAtomic } from "./pricing.js";

const FIXED_PRICE = "0.099967485680581341";

test("manual fixed rate preserves all 18 decimal places", () => {
  assert.equal(formatPriceAtomic(parsePriceAtomic(FIXED_PRICE)), FIXED_PRICE);
});

test("price cannot be changed by an unconfirmed settlement", () => {
  assert.throws(() => applyConfirmedPriceChange({
    ledger: { quotes: [] }, settlementConfirmed: false
  }), /confirmed settlement/);
});

test("confirmed buy settlement does not automatically change the manual price", () => {
  const ledger = { quotes: [], currentPriceUsdtPerSoby: FIXED_PRICE };
  const next = applyConfirmedPriceChange({ ledger, settlementConfirmed: true });
  assert.equal(next, ledger);
  assert.equal(next.currentPriceUsdtPerSoby, FIXED_PRICE);
});

test("confirmed return settlement does not automatically change the manual price", () => {
  const ledger = { returnQuotes: [], currentPriceUsdtPerSoby: FIXED_PRICE };
  const next = applyConfirmedPriceChange({ ledger, settlementConfirmed: true });
  assert.equal(next, ledger);
  assert.equal(next.currentPriceUsdtPerSoby, FIXED_PRICE);
});
