import test from "node:test";
import assert from "node:assert/strict";
import { statusRank, preferStatus } from "./status-rank.js";
import { reconcileLedgerWithD1 } from "./reconcile-ledger.js";

const oldDate = "2026-12-05T10:00:00.000Z";
const freshDate = "2026-12-07T10:00:00.000Z";

test("status precedence prevents a stale open quote from downgrading a paid order", () => {
  assert.equal(preferStatus("open", "paid"), "paid");
  assert.equal(preferStatus("paid", "open"), "paid");
  assert.equal(preferStatus("settled", "paid"), "settled");
  assert.equal(preferStatus("review", "payout_broadcast"), "payout_broadcast");
  assert.ok(statusRank("refunded") > statusRank("refund_broadcast"));
});

test("D1 states are merged into existing ledger quotes", () => {
  const ledger = {
    quotes: [{ orderId: "buy-1", status: "open", expiresAt: freshDate }],
    returnQuotes: []
  };
  const result = reconcileLedgerWithD1(ledger, [{
    orderId: "buy-1", chainId: 1, status: "paid", depositTxHash: "0xabc"
  }], new Date("2026-12-07T11:00:00.000Z"));
  assert.equal(result.changed, true);
  assert.equal(result.reconciledCount, 1);
  assert.equal(ledger.quotes[0].status, "paid");
  assert.equal(ledger.quotes[0].depositTxHash, "0xabc");
});

test("expired open quotes are closed before D1 status synchronization", () => {
  const ledger = {
    quotes: [
      { orderId: "buy-1", status: "open", expiresAt: oldDate },
      { orderId: "buy-2", status: "open", expiresAt: oldDate },
      { orderId: "buy-3", status: "paid", expiresAt: oldDate }
    ],
    returnQuotes: []
  };
  const result = reconcileLedgerWithD1(ledger, [
    { orderId: "buy-1", chainId: 1, status: "open" }
  ], new Date("2026-12-07T12:00:00.000Z"));
  assert.equal(result.expiredCount, 2);
  assert.equal(ledger.quotes[0].status, "expired");
  assert.equal(ledger.quotes[1].status, "expired");
  assert.equal(ledger.quotes[2].status, "paid");
});

test("remote paid state overrides expiry when funds were already received", () => {
  const ledger = {
    quotes: [{ orderId: "buy-1", status: "open", expiresAt: oldDate }],
    returnQuotes: []
  };
  reconcileLedgerWithD1(ledger, [
    { orderId: "buy-1", chainId: 1, status: "paid" }
  ], new Date("2026-12-07T12:00:00.000Z"));
  assert.equal(ledger.quotes[0].status, "paid");
});

test("remote D1 quotes not yet in the ledger are imported", () => {
  const ledger = { quotes: [], returnQuotes: [] };
  const result = reconcileLedgerWithD1(ledger, [
    { orderId: "return-1", chainId: 357812033857, status: "returned" }
  ], new Date("2026-12-07T12:00:00.000Z"));
  assert.equal(result.importedCount, 1);
  assert.equal(ledger.returnQuotes[0].orderId, "return-1");
});
