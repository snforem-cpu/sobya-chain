import test from "node:test";
import assert from "node:assert/strict";
import { handleTelegramWebhook } from "../src/airdrop.js";

const secret = "test-webhook-secret";

test("Telegram webhook refuses requests when D1 is not configured", async () => {
  const request = new Request("https://worker.example/telegram/webhook", {
    method: "POST",
    headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
    body: JSON.stringify({ update_id: 1 }),
  });
  const response = await handleTelegramWebhook(request, { TELEGRAM_WEBHOOK_SECRET: secret });
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "database_not_configured" });
});

test("Telegram webhook rejects requests with an invalid secret", async () => {
  const request = new Request("https://worker.example/telegram/webhook", {
    method: "POST",
    headers: { "X-Telegram-Bot-Api-Secret-Token": "wrong-secret" },
    body: JSON.stringify({ update_id: 1 }),
  });
  const response = await handleTelegramWebhook(request, {
    DB: {},
    TELEGRAM_WEBHOOK_SECRET: secret,
  });
  assert.equal(response.status, 401);
  assert.deepEqual(await response.json(), { error: "unauthorized" });
});

test("Telegram webhook rejects malformed JSON after authenticating the request", async () => {
  const request = new Request("https://worker.example/telegram/webhook", {
    method: "POST",
    headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
    body: "{",
  });
  const response = await handleTelegramWebhook(request, {
    DB: {},
    TELEGRAM_WEBHOOK_SECRET: secret,
  });
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "invalid_json" });
});

test("Telegram updates from group chats are ignored", async () => {
  const request = new Request("https://worker.example/telegram/webhook", {
    method: "POST",
    headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
    body: JSON.stringify({
      update_id: 2,
      message: {
        from: { id: 12345 },
        chat: { id: -100123, type: "supergroup" },
        text: "/start",
      },
    }),
  });
  const response = await handleTelegramWebhook(request, {
    DB: {},
    TELEGRAM_WEBHOOK_SECRET: secret,
  });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
});


test("Telegram webhook does not fail a message when best-effort referral maintenance errors", async () => {
  const request = new Request("https://worker.example/telegram/webhook", {
    method: "POST",
    headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
    body: JSON.stringify({
      update_id: 3,
      message: {
        from: { id: 12345 },
        chat: { id: 12345, type: "private" },
        text: "hello",
      },
    }),
  });
  const DB = {
    prepare() {
      return { bind() { return this; }, async first() { throw new Error("temporary_referral_lookup_failure"); } };
    },
  };
  const response = await handleTelegramWebhook(request, {
    DB,
    TELEGRAM_WEBHOOK_SECRET: secret,
  });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
});
