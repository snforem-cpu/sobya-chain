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

test("markets endpoint builds a live reserve-based snapshot from RPC data", async () => {
  const originalFetch = globalThis.fetch;
  const e18 = 10n ** 18n;
  const wsoby = "0x9669a3d516b3423d90f1ce81eacf0b363369e09c";
  const susd = "0xf111e9ffd085fc5bf678bc3200e531b956a6d363";
  const pair = "0xf540aa9f2231d30168f2684ca22586d84ebaf2f1";
  const factory = "0x35f59c1bb30e1fa29020294cb02bd770d6e3fa8e";
  const encodeString = value => "0x" + word(32) + word(value.length) + padded([...value].map(c => c.charCodeAt(0).toString(16).padStart(2,"0")).join(""));
  const encodeAddress = value => "0x" + value.slice(2).padStart(64,"0");
  globalThis.fetch = async (_url, options) => {
    const request = JSON.parse(options.body);
    let result;
    if (request.method === "eth_chainId") result = "0x534f425941";
    else if (request.method === "eth_blockNumber") result = "0x100";
    else if (request.method === "eth_getBlockByNumber") result = { timestamp: "0x1000" };
    else if (request.method === "eth_getLogs") result = [];
    else if (request.method === "eth_call") {
      const [call] = request.params;
      const target = call.to.toLowerCase(), selector = call.data.slice(0,10);
      if (target === factory && selector === "0x574f2ba3") result = "0x" + word(1);
      else if (target === factory && selector === "0x1e3dd18b") result = encodeAddress(pair);
      else if (target === pair && selector === "0x0dfe1681") result = encodeAddress(wsoby);
      else if (target === pair && selector === "0xd21220a7") result = encodeAddress(susd);
      else if (target === pair && selector === "0x0902f1ac") result = "0x" + word(700000n*e18) + word(70000n*e18) + word(4096);
      else if (target === wsoby && selector === "0x95d89b41") result = encodeString("WSOBY");
      else if (target === susd && selector === "0x95d89b41") result = encodeString("SUSD");
      else if ([wsoby,susd].includes(target) && selector === "0x313ce567") result = "0x" + word(18);
      else throw new Error("Unexpected eth_call " + target + " " + selector);
    } else throw new Error("Unexpected RPC method " + request.method);
    return new Response(JSON.stringify({ jsonrpc: "2.0", id: 1, result }), { status: 200, headers: { "content-type": "application/json" } });
  };
  try {
    const response = await worker.fetch(
      new Request("https://sobya-chain.workers.dev/api/dex/v1/markets"),
      {},
    );
    assert.equal(response.status, 200);
    const body = await response.json();
    assert.equal(body.network.chainId, 357812033857);
    assert.equal(body.summary.wsobyPrice.value, "0.1");
    assert.equal(body.summary.volume24h.volume, "0");
    assert.equal(body.summary.volume24h.trades, 0);
    assert.equal(body.pairs[0].token0.symbol, "WSOBY");
    assert.equal(body.pairs[0].token1.symbol, "SUSD");
  } finally {
    globalThis.fetch = originalFetch;
  }
});
