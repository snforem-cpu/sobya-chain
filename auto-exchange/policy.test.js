import test from "node:test";
import assert from "node:assert/strict";
import { AUTO_EXCHANGE_POLICY } from "./config.js";

test("exchange fee and quote validity remain configured independently of the market price", () => {
  assert.equal(AUTO_EXCHANGE_POLICY.exchangeFeeBps, 100);
  assert.equal(AUTO_EXCHANGE_POLICY.quoteValiditySeconds, 600);
});

test("exchange price is manually fixed and never changes automatically", () => {
  assert.equal(AUTO_EXCHANGE_POLICY.pricingMode, "manual-fixed");
});

test("the same inventory EVM address is configured for Ethereum and SOBYA", () => {
  assert.equal(AUTO_EXCHANGE_POLICY.inventoryWalletEvmAddress, "0xebdb899fFE84a89e1d576964b640491c135651AD");
  assert.equal(AUTO_EXCHANGE_POLICY.ethereumChainId, 1);
  assert.equal(AUTO_EXCHANGE_POLICY.sobyaEvmChainId, 357812033857);
});

test("both exchange directions share the same enabled trading and payout gates", () => {
  assert.equal(AUTO_EXCHANGE_POLICY.tradingEnabled, true);
  assert.equal(AUTO_EXCHANGE_POLICY.payoutEnabled, true);
});
