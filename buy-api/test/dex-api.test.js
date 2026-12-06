import test from "node:test";
import assert from "node:assert/strict";
import worker, { decodeAbiString, decimalString, ratioString } from "../src/index.js";

const word = value => BigInt(value).toString(16).padStart(64, "0");
const padded = value => value.padEnd(64, "0");

test("decodes ABI dynamic token symbols", () => {
  const encoded = "0x" + word(32) + word(4) + padded("534f4259");
  assert.equal(decodeAbiString(encoded), "SOBY");
});

test("decodes bytes32 token symbols", () => {
  const encoded = "0x" + padded("57534f4259");
  assert.equal(decodeAbiString(encoded), "WSOBY");
});

test("formats raw token units without floating-point rounding", () => {
  assert.equal(decimalString(123450000n, 6), "123.45");
  assert.equal(decimalString(1000000000000000000n, 18), "1");
});

test("calculates reserve-ratio prices with integer arithmetic", () => {
  const e18 = 10n ** 18n;
  assert.equal(ratioString(700000n * e18, 70000n * e18, 18, 18), "0.1");
  assert.equal(ratioString(0n, 1n, 18, 18), null);
});

test("public API documentation endpoint is accessible without origin restrictions", async () => {
  const response = await worker.fetch(
    new Request("https://sobya-chain.workers.dev/api/dex/v1/docs"),
    {},
  );
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("access-control-allow-origin"), "*");
  const body = await response.json();
  assert.equal(body.name, "SOBYA DEX Market Data API");
  assert.ok(body.endpoints.some(endpoint => endpoint.path === "/api/dex/v1/markets"));
});

test("public DEX API preflight allows browser clients", async () => {
  const response = await worker.fetch(
    new Request("https://sobya-chain.workers.dev/api/dex/v1/markets", { method: "OPTIONS" }),
    {},
  );
  assert.equal(response.status, 204);
  assert.equal(response.headers.get("access-control-allow-origin"), "*");
});
