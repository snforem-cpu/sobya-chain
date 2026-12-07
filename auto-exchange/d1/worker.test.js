import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.js";

function database({ price = "0.099967485680581341", includeState = true, order = null } = {}) {
  const rows = [];
  return {
    rows,
    prepare(sql) {
      let args = [];
      const statement = {
        bind(...values) { args = values; return statement; },
        async first() {
          if (sql.includes("exchange_state")) return includeState ? { current_price_usdt_per_soby: price, updated_at: "2026-12-07T00:00:00.000Z" } : null;
          if (sql.includes("exchange_quotes WHERE order_id")) return order;
          if (sql.includes("COUNT(*)")) return { total: 0 };
          return null;
        },
        async run() { rows.push({ sql, args }); return { success: true }; },
        async all() { return { results: [] }; }
      };
      return statement;
    },
    async batch(statements) { return Promise.all(statements.map(s => s.run())); }
  };
}

async function call(path, { method = "GET", body, origin = "https://snforem-cpu.github.io", env = {} } = {}) {
  const request = new Request("https://sobya-buy-api.snforem.workers.dev" + path, {
    method,
    headers: { Origin: origin, ...(body ? { "content-type": "application/json" } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {})
  });
  return worker.fetch(request, { DB: database(), ...env });
}

test("health endpoint returns online without exposing internals", async () => {
  const response = await call("/health");
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { service: "SOBYA Auto Exchange API", status: "ok" });
});

test("price endpoint returns the manually configured fixed rate and metadata", async () => {
  const response = await call("/v1/price", { env: { DB: database() } });
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.price, "0.099967485680581341");
  assert.equal(body.pricingMode, "manual");
  assert.equal(body.updatedAt, "2026-12-07T00:00:00.000Z");
  assert.equal(body.feeBps, 100);
  assert.equal(body.quoteValiditySeconds, 600);
  assert.equal("priceSource" in body, false);
  assert.equal("twapSeconds" in body, false);
});

test("buy quote reserves exact unique USDT amount and calculates net SOBY from D1 price", async () => {
  const DB = database({ price: "0.005" });
  const response = await call("/v1/quote", {
    method: "POST",
    env: { DB },
    body: { direction: "buy", sender: "0x1111111111111111111111111111111111111111", amount: "10" }
  });
  assert.equal(response.status, 200);
  const quote = await response.json();
  assert.equal(quote.paymentAmount, "10.000001");
  assert.equal(quote.payoutAmount, "1980.000198");
  assert.equal(quote.quotedPrice, "0.005");
  assert.equal(quote.exchangeFeeBps, 100);
  assert.equal(quote.chainId, 1);
  assert.equal(quote.depositAddress.toLowerCase(), "0xebdb899ffe84a89e1d576964b640491c135651ad");
  assert.equal("priceSource" in quote, false);
  assert.equal("quoteUnit" in quote, false);
  assert.equal("twapSeconds" in quote, false);
  assert.equal(DB.rows.filter(row => row.sql.includes("INSERT INTO exchange_quotes")).length, 1);
});

test("return quote reserves exact unique SOBY amount and calculates net USDT", async () => {
  const DB = database({ price: "0.005" });
  const response = await call("/v1/quote", {
    method: "POST",
    env: { DB },
    body: { direction: "return", sender: "0x1111111111111111111111111111111111111111", amount: "1000" }
  });
  assert.equal(response.status, 200);
  const quote = await response.json();
  assert.equal(quote.paymentAmount, "1000.000000000000000001");
  assert.equal(quote.payoutAmount, "4.95");
  assert.equal(quote.quotedPrice, "0.005");
  assert.equal(quote.exchangeFeeBps, 100);
  assert.equal(quote.chainId, 357812033857);
  assert.equal(quote.tokenAddress, null);
});
test("accepts fractional USDT buy amounts and SOBY return amounts", async () => {
  const sender = "0x1111111111111111111111111111111111111111";
  const buyResponse = await call("/v1/quote", {
    method: "POST", env: { DB: database() },
    body: { direction: "buy", sender, amount: "0.5" }
  });
  assert.equal(buyResponse.status, 200);
  const buy = await buyResponse.json();
  assert.equal(buy.paymentAmount, "0.500001");
  assert.equal(buy.paymentAmountAtomic, "500001");

  const returnResponse = await call("/v1/quote", {
    method: "POST", env: { DB: database() },
    body: { direction: "return", sender, amount: "0.5" }
  });
  assert.equal(returnResponse.status, 200);
  const returned = await returnResponse.json();
  assert.equal(returned.paymentAmount, "0.500000000000000001");
  assert.equal(returned.paymentAmountAtomic, "500000000000000001");
});

test("price endpoint fails closed when the manual price state is missing", async () => {
  const response = await call("/v1/price", { env: { DB: database({ includeState: false }) } });
  assert.equal(response.status, 503);
  assert.match((await response.json()).error, /Manual exchange price is not configured/);
});

test("public order endpoint returns only safe status fields", async () => {
  const order = {
    order_id: "SOBYA-0123456789ABCDEF0123456789ABCDEF",
    direction: "buy", status: "settled",
    expires_at: "2026-12-07T00:10:00.000Z",
    updated_at: "2026-12-07T00:05:00.000Z"
  };
  const response = await call("/v1/order/" + order.order_id, { env: { DB: database({ order }) } });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    orderId: order.order_id, direction: "buy", status: "settled",
    expiresAt: order.expires_at, updatedAt: order.updated_at
  });
});

test("public order endpoint returns 404 for an unknown order", async () => {
  const response = await call("/v1/order/SOBYA-0123456789ABCDEF0123456789ABCDEF");
  assert.equal(response.status, 404);
});

test("manual price update endpoint rejects requests without GitHub OIDC", async () => {
  const response = await call("/internal/set-price", {
    method: "POST", body: { price: "0.1" }
  });
  assert.equal(response.status, 401);
});

test("quote creation fails when the D1 exchange price state is not initialized", async () => {
  const DB = database({ includeState: false });
  const response = await call("/v1/quote", {
    method: "POST",
    env: { DB },
    body: { direction: "buy", sender: "0x1111111111111111111111111111111111111111", amount: "10" }
  });
  assert.equal(response.status, 400);
  assert.match((await response.json()).error, /Exchange price state is not initialized/);
  assert.equal(DB.rows.filter(row => row.sql.includes("INSERT INTO exchange_quotes")).length, 0);
});

test("public price endpoint keeps browser access restricted to the official origin", async () => {
  const badOrigin = await call("/v1/price", { origin: "https://evil.example", env: { DB: database() } });
  assert.equal(badOrigin.status, 200);
  assert.equal(badOrigin.headers.get("access-control-allow-origin"), "https://snforem-cpu.github.io");
  const badAmount = await call("/v1/quote", {
    method: "POST",
    env: { DB: database() },
    body: { direction: "buy", sender: "0x1111111111111111111111111111111111111111", amount: "1.0000001" }
  });
  assert.equal(badAmount.status, 400);
});

test("internal D1 endpoints reject requests without a valid GitHub OIDC token", async () => {
  const read = await call("/internal/open-quotes", { env: { DB: database() } });
  assert.equal(read.status, 401);
  const write = await call("/internal/sync-ledger", {
    method: "POST",
    env: { DB: database() },
    body: { quotes: [], returnQuotes: [] }
  });
  assert.equal(write.status, 401);
});
