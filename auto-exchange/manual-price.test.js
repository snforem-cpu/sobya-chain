import test from "node:test";
import assert from "node:assert/strict";
import { readManualPrice } from "./manual-price.js";

const RATE = "0.099967485680581341";

test("reads the manually configured fixed rate from the official Auto Exchange API", async () => {
  let requestedUrl = "";
  const price = await readManualPrice({
    fetchImpl: async url => {
      requestedUrl = url;
      return new Response(JSON.stringify({ price: RATE, pricingMode: "manual" }), { status: 200 });
    }
  });
  assert.equal(price, RATE);
  assert.equal(requestedUrl, "https://sobya-buy-api.snforem.workers.dev/v1/price");
});

test("rejects non-manual or missing price responses", async () => {
  await assert.rejects(
    readManualPrice({ fetchImpl: async () => new Response(JSON.stringify({ price: RATE, pricingMode: "twap" }), { status: 200 }) }),
    /manually configured fixed price/
  );
});

test("fails closed when the fixed-price API is unavailable", async () => {
  await assert.rejects(
    readManualPrice({ fetchImpl: async () => new Response(JSON.stringify({ error: "unavailable" }), { status: 503 }) }),
    /unavailable/
  );
});
