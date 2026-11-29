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


for (const [taskKey, expectedUrl, expectedLabel] of [
  ["official_channel", "https://t.me/SOBYAOfficial", "الانضمام إلى القناة"],
  ["community_group", "https://t.me/SOBYACommunity", "الانضمام إلى المجموعة"],
]) {
  test(`airdrop ${taskKey} task displays a join link and a separate verification button`, async () => {
    const sent = [];
    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (_url, options) => {
      const payload = JSON.parse(options.body);
      sent.push(payload);
      return new Response(JSON.stringify({ ok: true, result: { status: "member" } }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    };
    const DB = {
      prepare(sql) {
        return {
          bind() { return this; },
          async first() {
            if (sql.includes("airdrop_user_preferences")) return { language: "ar" };
            return { telegram_user_id: "12345" };
          },
        };
      },
    };
    try {
      const request = new Request("https://worker.example/telegram/webhook", {
        method: "POST",
        headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
        body: JSON.stringify({
          update_id: 50,
          callback_query: {
            id: "callback-1",
            from: { id: 12345 },
            message: { message_id: 1, chat: { id: 12345, type: "private" } },
            data: `airdrop:task:${taskKey}`,
          },
        }),
      });
      const response = await handleTelegramWebhook(request, {
        DB,
        TELEGRAM_WEBHOOK_SECRET: secret,
        TELEGRAM_BOT_TOKEN: "test-token",
        SOBYA_CHANNEL_ID: "@SOBYAOfficial",
        SOBYA_GROUP_ID: "@SOBYACommunity",
      });
      assert.equal(response.status, 200);
      const message = sent.find((item) => item.text?.includes("مهمة الانضمام"));
      assert.ok(message, "task instructions should be sent in Arabic");
      assert.match(message.text, /1 SOBY/);
      assert.equal(message.reply_markup.inline_keyboard[0][0].url, expectedUrl);
      assert.equal(message.reply_markup.inline_keyboard[0][0].text, expectedLabel);
      assert.equal(message.reply_markup.inline_keyboard[1][0].callback_data, `airdrop:verify:${taskKey}`);
    } finally {
      globalThis.fetch = originalFetch;
    }
  });
}


for (const [taskKey, expectedUrl, expectedLabel] of [
  ["sobya_proof", "https://snforem-cpu.github.io/sobya-chain/proof-suite/#file", "فتح أداة إثبات الملفات"],
  ["invoice_proof", "https://snforem-cpu.github.io/sobya-chain/proof-suite/#invoice-register", "فتح أداة إثبات الفواتير"],
]) {
  test(`airdrop ${taskKey} task provides the correct live tool link`, async () => {
    const sent = [];
    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (_url, options) => {
      sent.push(JSON.parse(options.body));
      return new Response(JSON.stringify({ ok: true, result: true }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    };
    const DB = {
      prepare(sql) {
        return {
          bind() { return this; },
          async first() {
            if (sql.includes("FROM airdrop_referrals r")) return null;
            if (sql.includes("airdrop_user_preferences")) return { language: "ar" };
            return { telegram_user_id: "12345" };
          },
        };
      },
    };
    try {
      const request = new Request("https://worker.example/telegram/webhook", {
        method: "POST",
        headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
        body: JSON.stringify({
          update_id: 51,
          callback_query: {
            id: "tool-link-callback",
            from: { id: 12345 },
            message: { message_id: 2, chat: { id: 12345, type: "private" } },
            data: `airdrop:task:${taskKey}`,
          },
        }),
      });
      const response = await handleTelegramWebhook(request, {
        DB,
        TELEGRAM_WEBHOOK_SECRET: secret,
        TELEGRAM_BOT_TOKEN: "test-token",
      });
      assert.equal(response.status, 200);
      const message = sent.find(item => item.reply_markup?.inline_keyboard?.[0]?.[0]?.url);
      assert.ok(message, "tool task should include a clickable URL button");
      assert.equal(message.reply_markup.inline_keyboard[0][0].url, expectedUrl);
      assert.equal(message.reply_markup.inline_keyboard[0][0].text, expectedLabel);
      assert.ok(sent.some(item => item.text?.includes(`/submit ${taskKey}`)), "task should explain how to submit the test");
    } finally {
      globalThis.fetch = originalFetch;
    }
  });
}

test("invite dashboard shows successful referrals and referral reward balances", async () => {
  const sent = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (_url, options) => {
    sent.push(JSON.parse(options.body));
    return new Response(JSON.stringify({ ok: true, result: true }), {
      status: 200,
      headers: { "content-type": "application/json" },
    });
  };
  const DB = {
    prepare(sql) {
      return {
        bind() { return this; },
        async first() {
          if (sql.includes("FROM airdrop_referrals r")) return null;
          if (sql.includes("SUM(CASE WHEN status='qualified'")) return { successful: 3, pending: 2 };
          if (sql.includes("reason LIKE 'referral:invited:%'")) return { awaiting: 20, paid: 10 };
          if (sql.includes("airdrop_user_preferences")) return { language: "ar" };
          return { telegram_user_id: "12345" };
        },
      };
    },
  };
  try {
    const request = new Request("https://worker.example/telegram/webhook", {
      method: "POST",
      headers: { "X-Telegram-Bot-Api-Secret-Token": secret },
      body: JSON.stringify({
        update_id: 52,
        callback_query: {
          id: "invite-dashboard-callback",
          from: { id: 12345 },
          message: { message_id: 3, chat: { id: 12345, type: "private" } },
          data: "airdrop:invite",
        },
      }),
    });
    const response = await handleTelegramWebhook(request, {
      DB,
      TELEGRAM_WEBHOOK_SECRET: secret,
      TELEGRAM_BOT_TOKEN: "test-token",
      TELEGRAM_BOT_USERNAME: "SOBYA_Airdrop_Bot",
    });
    assert.equal(response.status, 200);
    const message = sent.find(item => item.text?.includes("الإحالات الناجحة"));
    assert.ok(message);
    assert.match(message.text, /الإحالات الناجحة: 3/);
    assert.match(message.text, /قيد إكمال المهام: 2/);
    assert.match(message.text, /مكافآت الإحالات: 30 SOBY/);
    assert.match(message.text, /بانتظار التحويل: 20 SOBY/);
    assert.match(message.text, /تم تحويلها: 10 SOBY/);
    assert.match(message.text, /10 SOBY لكل إحالة/);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
