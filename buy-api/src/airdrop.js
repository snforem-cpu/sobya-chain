const response = (body, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
});

async function telegram(env, method, payload) {
  const token = env.TELEGRAM_BOT_TOKEN;
  if (!token) throw new Error("telegram_bot_not_configured");
  const result = await fetch(`https://api.telegram.org/bot${token}/${method}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(payload),
  });
  const data = await result.json().catch(() => null);
  if (!result.ok || !data?.ok) throw new Error("telegram_api_request_failed");
  return data.result;
}

function menu(language) {
  const labels = language === "ar"
    ? { balance: "رصيدي", language: "تغيير اللغة", invite: "دعوة الأصدقاء" }
    : { balance: "My balance", language: "Change language", invite: "Invite friends" };
  return {
    inline_keyboard: [[
      { text: labels.balance, callback_data: "airdrop:balance" },
      { text: labels.invite, callback_data: "airdrop:invite" },
    ], [
      { text: labels.language, callback_data: "airdrop:language" },
    ]],
  };
}

function languageKeyboard() {
  return { inline_keyboard: [[
    { text: "English", callback_data: "airdrop:lang:en" },
    { text: "العربية", callback_data: "airdrop:lang:ar" },
  ]] };
}

async function getLanguage(env, userId) {
  const row = await env.DB.prepare(
    "SELECT language FROM airdrop_user_preferences WHERE telegram_user_id=?"
  ).bind(userId).first();
  return row?.language === "ar" ? "ar" : "en";
}

async function saveLanguage(env, userId, language) {
  const now = Math.floor(Date.now() / 1000);
  await env.DB.prepare(`
    INSERT INTO airdrop_user_preferences (telegram_user_id, language, created_at, updated_at)
    VALUES (?, ?, ?, ?)
    ON CONFLICT(telegram_user_id) DO UPDATE SET language=excluded.language, updated_at=excluded.updated_at
  `).bind(userId, language, now, now).run();
}

async function registerParticipant(env, from, startPayload) {
  const userId = String(from.id);
  const now = Math.floor(Date.now() / 1000);
  const username = typeof from.username === "string" ? from.username.slice(0, 64) : null;
  let referrerId = null;

  if (typeof startPayload === "string" && /^ref_\d{1,20}$/.test(startPayload)) {
    const candidate = startPayload.slice(4);
    if (candidate !== userId) {
      const referrer = await env.DB.prepare(
        "SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?"
      ).bind(candidate).first();
      if (referrer) referrerId = candidate;
    }
  }

  const inserted = await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_participants
      (telegram_user_id, telegram_username, referred_by_telegram_id, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?)
  `).bind(userId, username, referrerId, now, now).run();

  await env.DB.prepare(`
    UPDATE airdrop_participants SET telegram_username=?, updated_at=?
    WHERE telegram_user_id=?
  `).bind(username, now, userId).run();

  const isNew = Number(inserted.meta?.changes || 0) > 0;
  if (isNew && referrerId) {
    await env.DB.prepare(`
      INSERT OR IGNORE INTO airdrop_referrals
        (invitee_telegram_id, referrer_telegram_id, status, created_at)
      VALUES (?, ?, 'pending', ?)
    `).bind(userId, referrerId, now).run();
  }

  await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_user_preferences
      (telegram_user_id, language, created_at, updated_at)
    VALUES (?, 'en', ?, ?)
  `).bind(userId, now, now).run();

  // Registration is verified by Telegram identity and credited to the manual payout queue.
  await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_task_claims
      (telegram_user_id, task_key, status, reviewed_by, created_at, reviewed_at)
    VALUES (?, 'registration', 'approved', 'system', ?, ?)
  `).bind(userId, now, now).run();
  await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_rewards
      (telegram_user_id, reason, amount_soby, status, budget_bucket, created_at)
    SELECT ?, 'task:registration', reward_soby, 'queued', 'core', ?
    FROM airdrop_tasks WHERE task_key='registration' AND enabled=1
  `).bind(userId, now).run();

  return { userId, isNew };
}

async function showBalance(env, chatId, userId, language) {
  const row = await env.DB.prepare(
    "SELECT pending_review_soby, approved_awaiting_payout_soby, paid_soby FROM airdrop_participant_balances WHERE telegram_user_id=?"
  ).bind(userId).first() || {};
  const pending = Number(row.pending_review_soby || 0);
  const approved = Number(row.approved_awaiting_payout_soby || 0);
  const paid = Number(row.paid_soby || 0);
  const total = pending + approved + paid;

  const message = language === "ar"
    ? `💎 رصيد SOBYA Airdrop

إجمالي المكافآت المسجلة: ${total} SOBY

⏳ قيد المراجعة: ${pending} SOBY
✅ معتمد وينتظر التحويل: ${approved} SOBY
💸 تم تحويله: ${paid} SOBY

المكافآت المعتمدة تُحوّل يدوياً بعد المراجعة. هذه أرصدة حملة وليست رصيداً موجوداً في محفظتك بعد.`
    : `💎 SOBYA Airdrop balance

Total recorded rewards: ${total} SOBY

⏳ Pending review: ${pending} SOBY
✅ Approved / awaiting payout: ${approved} SOBY
💸 Paid: ${paid} SOBY

Approved rewards are sent manually after review. These are campaign credits, not tokens already in your wallet.`;

  await telegram(env, "sendMessage", {
    chat_id: chatId,
    text: message,
    reply_markup: menu(language),
  });
}

export async function handleTelegramWebhook(request, env) {
  if (!env.DB) return response({ error: "database_not_configured" }, 503);
  const expected = env.TELEGRAM_WEBHOOK_SECRET;
  const supplied = request.headers.get("X-Telegram-Bot-Api-Secret-Token") || "";
  if (!expected || supplied !== expected) return response({ error: "unauthorized" }, 401);

  let update;
  try { update = await request.json(); }
  catch { return response({ error: "invalid_json" }, 400); }

  try {
    if (update?.message?.from && update.message.chat?.id && update.message.chat.type === "private") {
      const from = update.message.from;
      const chatId = update.message.chat.id;
      const text = String(update.message.text || "").trim();
      const match = text.match(/^\/start(?:\s+([^\s]+))?/);
      if (match) {
        const { userId, isNew } = await registerParticipant(env, from, match[1] || null);
        const language = await getLanguage(env, userId);
        const welcome = language === "ar"
          ? `أهلاً بك في SOBYA Airdrop 💎\n\n${isNew ? "تم تسجيلك بنجاح." : "أنت مسجل بالفعل."}\n\nأكمل المهام واجمع مكافآت SOBY. تتم مراجعة المكافآت ثم تحويلها يدوياً.`
          : `Welcome to SOBYA Airdrop 💎\n\n${isNew ? "You are registered successfully." : "You are already registered."}\n\nComplete tasks to earn SOBY rewards. Rewards are reviewed and paid manually.`;
        await telegram(env, "sendMessage", { chat_id: chatId, text: welcome, reply_markup: menu(language) });
      } else if (/^\/(balance|mybalance)(?:@\w+)?$/.test(text)) {
        const userId = String(from.id);
        const exists = await env.DB.prepare("SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first();
        if (!exists) {
          await telegram(env, "sendMessage", { chat_id: chatId, text: "Please use /start first." });
        } else {
          await showBalance(env, chatId, userId, await getLanguage(env, userId));
        }
      } else if (/^\/language(?:@\w+)?$/.test(text)) {
        await telegram(env, "sendMessage", {
          chat_id: chatId,
          text: "Choose your language / اختر لغتك",
          reply_markup: languageKeyboard(),
        });
      }
    }

    if (update?.callback_query?.from && update.callback_query.message?.chat?.id) {
      const query = update.callback_query;
      const userId = String(query.from.id);
      const chatId = query.message.chat.id;
      const action = String(query.data || "");
      const participant = await env.DB.prepare(
        "SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?"
      ).bind(userId).first();

      if (action === "airdrop:language") {
        await telegram(env, "sendMessage", {
          chat_id: chatId,
          text: "Choose your language / اختر لغتك",
          reply_markup: languageKeyboard(),
        });
      } else if (action === "airdrop:lang:en" || action === "airdrop:lang:ar") {
        if (participant) {
          const language = action.endsWith(":ar") ? "ar" : "en";
          await saveLanguage(env, userId, language);
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar" ? "تم تغيير اللغة إلى العربية." : "Language changed to English.",
            reply_markup: menu(language),
          });
        }
      } else if (action === "airdrop:balance" && participant) {
        await showBalance(env, chatId, userId, await getLanguage(env, userId));
      } else if (action === "airdrop:invite" && participant) {
        const language = await getLanguage(env, userId);
        const username = String(env.TELEGRAM_BOT_USERNAME || "").replace(/^@/, "");
        if (!/^[A-Za-z0-9_]{5,32}$/.test(username)) {
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar"
              ? "رابط الدعوة غير متاح حالياً. يرجى المحاولة لاحقاً."
              : "Your invite link is not configured yet. Please try again later.",
          });
        } else {
          const link = `https://t.me/${username}?start=ref_${userId}`;
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar"
              ? `رابط دعوتك إلى SOBYA Airdrop:\n${link}\n\nتُحتسب مكافأة الإحالة بعد إكمال صديقك جميع المهام واجتياز المراجعة.`
              : `Your SOBYA Airdrop invite link:\n${link}\n\nReferral rewards are counted only after your friend completes all tasks and passes review.`,
            reply_markup: menu(language),
          });
        }
      }
      await telegram(env, "answerCallbackQuery", { callback_query_id: query.id });
    }

    return response({ ok: true });
  } catch {
    // Do not return provider details or secrets to Telegram.
    return response({ error: "webhook_processing_failed" }, 500);
  }
}
