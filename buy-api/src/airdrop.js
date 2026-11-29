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
    ? { balance: "رصيدي", withdraw: "طلب سحب", language: "تغيير اللغة", invite: "دعوة الأصدقاء" }
    : { balance: "My balance", withdraw: "Withdraw", language: "Change language", invite: "Invite friends" };
  return {
    inline_keyboard: [[
      { text: labels.balance, callback_data: "airdrop:balance" },
      { text: language === "ar" ? "المهام" : "Tasks", callback_data: "airdrop:tasks" },
    ], [
      { text: labels.withdraw, callback_data: "airdrop:withdraw" },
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

async function getReferralSummary(env, userId) {
  const counts = await env.DB.prepare(`
    SELECT
      SUM(CASE WHEN status='qualified' THEN 1 ELSE 0 END) AS successful,
      SUM(CASE WHEN status='pending' THEN 1 ELSE 0 END) AS pending
    FROM airdrop_referrals WHERE referrer_telegram_id=?
  `).bind(userId).first() || {};
  const rewards = await env.DB.prepare(`
    SELECT
      SUM(CASE WHEN status='queued' THEN amount_soby ELSE 0 END) AS awaiting,
      SUM(CASE WHEN status='paid' THEN amount_soby ELSE 0 END) AS paid
    FROM airdrop_rewards
    WHERE telegram_user_id=? AND reason LIKE 'referral:invited:%'
  `).bind(userId).first() || {};
  return {
    successful: Number(counts.successful || 0),
    pending: Number(counts.pending || 0),
    awaiting: Number(rewards.awaiting || 0),
    paid: Number(rewards.paid || 0),
  };
}

async function showBalance(env, chatId, userId, language) {
  const row = await env.DB.prepare(
    "SELECT pending_review_soby, approved_awaiting_payout_soby, paid_soby FROM airdrop_participant_balances WHERE telegram_user_id=?"
  ).bind(userId).first() || {};
  const pending = Number(row.pending_review_soby || 0);
  const approved = Number(row.approved_awaiting_payout_soby || 0);
  const paid = Number(row.paid_soby || 0);
  const total = pending + approved + paid;
  const referrals = await getReferralSummary(env, userId);
  const referralTotal = referrals.awaiting + referrals.paid;

  const message = language === "ar"
    ? `💎 رصيد SOBYA Airdrop\n\nإجمالي المكافآت المسجلة: ${total} SOBY\n\n⏳ قيد المراجعة: ${pending} SOBY\n✅ معتمد وينتظر التحويل: ${approved} SOBY\n💸 تم تحويله: ${paid} SOBY\n\n👥 الإحالات الناجحة: ${referrals.successful}\n⌛ إحالات بانتظار إكمال المهام: ${referrals.pending}\n🎁 مكافآت الإحالات: ${referralTotal} SOBY\n⏳ بانتظار التحويل: ${referrals.awaiting} SOBY\n💸 تم تحويلها: ${referrals.paid} SOBY\n\nالمكافآت المعتمدة تُحوّل يدوياً بعد المراجعة. هذه أرصدة حملة وليست رصيداً موجوداً في محفظتك بعد.`
    : `💎 SOBYA Airdrop balance\n\nTotal recorded rewards: ${total} SOBY\n\n⏳ Pending review: ${pending} SOBY\n✅ Approved / awaiting payout: ${approved} SOBY\n💸 Paid: ${paid} SOBY\n\n👥 Successful referrals: ${referrals.successful}\n⌛ Referrals still completing tasks: ${referrals.pending}\n🎁 Referral rewards: ${referralTotal} SOBY\n⏳ Awaiting payout: ${referrals.awaiting} SOBY\n💸 Paid: ${referrals.paid} SOBY\n\nApproved rewards are sent manually after review. These are campaign credits, not tokens already in your wallet.`;

  await telegram(env, "sendMessage", {
    chat_id: chatId,
    text: message,
    reply_markup: menu(language),
  });
}


const TASKS = [
  ["official_channel", "Join official channel", "انضم إلى القناة الرسمية", 1],
  ["community_group", "Join community group", "انضم إلى مجموعة المجتمع", 1],
  ["wallet", "Submit your SOBYA wallet", "أرسل عنوان محفظة SOBYA", 1],
  ["sobya_proof", "Try SOBYA Proof", "جرّب SOBYA Proof", 1],
  ["invoice_proof", "Try Invoice Proof", "جرّب Invoice Proof", 1],
  ["metamask_network", "Add SOBYA network", "أضف شبكة SOBYA إلى محفظتك", 5],
];

async function addQueuedReward(env, userId, taskKey, now) {
  await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_rewards
      (telegram_user_id, reason, amount_soby, status, budget_bucket, created_at)
    SELECT ?, ?, reward_soby, 'queued', 'core', ?
    FROM airdrop_tasks WHERE task_key=? AND enabled=1
  `).bind(userId, `task:${taskKey}`, now, taskKey).run();
}

export async function qualifyReferralIfComplete(env, userId, now) {
  const eligibility = await env.DB.prepare(`
    SELECT r.referrer_telegram_id,
      (SELECT COUNT(*) FROM airdrop_task_claims
       WHERE telegram_user_id=? AND status='approved'
         AND task_key IN ('registration','official_channel','community_group','wallet','sobya_proof','invoice_proof','metamask_network')) AS approved_task_count,
      (SELECT COUNT(*) FROM airdrop_referrals
       WHERE referrer_telegram_id=r.referrer_telegram_id AND status='qualified') AS qualified_referral_count
    FROM airdrop_referrals r
    WHERE r.invitee_telegram_id=? AND r.status='pending'
  `).bind(userId, userId).first();
  if (!eligibility || Number(eligibility.approved_task_count) !== 7 ||
      Number(eligibility.qualified_referral_count) >= 5) return false;
  try {
    await env.DB.batch([
      env.DB.prepare(`
        UPDATE airdrop_referrals AS current_referral SET status='qualified',qualified_at=?
        WHERE invitee_telegram_id=? AND status='pending'
          AND (SELECT COUNT(*) FROM airdrop_task_claims
               WHERE telegram_user_id=? AND status='approved'
                 AND task_key IN ('registration','official_channel','community_group','wallet','sobya_proof','invoice_proof','metamask_network'))=7
          AND (SELECT COUNT(*) FROM airdrop_referrals AS qualified_referral
               WHERE qualified_referral.referrer_telegram_id=current_referral.referrer_telegram_id
                 AND qualified_referral.status='qualified') < 5
      `).bind(now, userId, userId),
      env.DB.prepare(`
        INSERT OR IGNORE INTO airdrop_rewards
          (telegram_user_id,reason,amount_soby,status,budget_bucket,created_at)
        SELECT invitee_telegram_id,'referral:invitee',10,'queued','referral',?
        FROM airdrop_referrals
        WHERE invitee_telegram_id=? AND status='qualified'
      `).bind(now, userId),
      env.DB.prepare(`
        INSERT OR IGNORE INTO airdrop_rewards
          (telegram_user_id,reason,amount_soby,status,budget_bucket,created_at)
        SELECT referrer_telegram_id,'referral:invited:' || invitee_telegram_id,10,'queued','referral',?
        FROM airdrop_referrals
        WHERE invitee_telegram_id=? AND status='qualified'
      `).bind(now, userId)
    ]);
    return true;
  } catch (error) {
    // Referral funds have their own cap; exhausting it must not undo a valid core task.
    if (String(error?.message || "").includes("airdrop_budget_exhausted")) return false;
    throw error;
  }
}

async function claimTask(env, userId, taskKey, proof, automatic = false) {
  const task = await env.DB.prepare(
    "SELECT task_key, reward_soby FROM airdrop_tasks WHERE task_key=? AND enabled=1"
  ).bind(taskKey).first();
  if (!task) return { error: "unknown_task" };
  const now = Math.floor(Date.now() / 1000);
  const status = automatic ? "approved" : "pending";
  const inserted = await env.DB.prepare(`
    INSERT OR IGNORE INTO airdrop_task_claims
      (telegram_user_id, task_key, status, proof_reference, reviewed_by, created_at, reviewed_at)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `).bind(userId, taskKey, status, proof || null, automatic ? "system" : null, now, automatic ? now : null).run();
  if (!Number(inserted.meta?.changes || 0)) return { error: "already_submitted" };
  if (automatic) {
    try { await addQueuedReward(env, userId, taskKey, now); }
    catch (error) {
      await env.DB.prepare("DELETE FROM airdrop_task_claims WHERE telegram_user_id=? AND task_key=? AND status='approved'").bind(userId, taskKey).run();
      if (String(error?.message || "").includes("airdrop_budget_exhausted")) return { error: "budget_exhausted" };
      throw error;
    }
    await qualifyReferralIfComplete(env, userId, now);
  }
  return { status, reward: Number(task.reward_soby), claimId: Number(inserted.meta?.last_row_id || 0) };
}

async function verifyMembership(env, chatId, userId) {
  if (!chatId) return false;
  const member = await telegram(env, "getChatMember", { chat_id: chatId, user_id: Number(userId) });
  return ["creator", "administrator", "member"].includes(member.status) ||
    (member.status === "restricted" && member.is_member === true);
}

function telegramJoinUrl(destination) {
  const username = String(destination || "").trim().replace(/^@/, "");
  return /^[A-Za-z0-9_]{5,32}$/.test(username) ? `https://t.me/${username}` : null;
}

async function showTasks(env, chatId, userId, language) {
  const claims = await env.DB.prepare("SELECT task_key,status FROM airdrop_task_claims WHERE telegram_user_id=?").bind(userId).all();
  const byKey = new Map((claims.results || []).map(x => [x.task_key, x.status]));
  const rows = TASKS.map(([key, en, ar, reward]) => {
    const status = byKey.get(key);
    const suffix = status === "approved" ? " ✓" : status === "pending" ? " …" : status === "rejected" ? " ✕" : "";
    const title = language === "ar" ? ar : en;
    return [{ text: `${title} · ${reward} SOBY` + suffix, callback_data: `airdrop:task:${key}` }];
  });
  await telegram(env, "sendMessage", {
    chat_id: chatId,
    text: language === "ar" ? "اختر مهمة لعرض تعليمات إكمالها. المهام اليدوية تخضع للمراجعة." : "Choose a task to see how to complete it. Manual tasks require review.",
    reply_markup: { inline_keyboard: [...rows, [{ text: language === "ar" ? "رصيدي" : "My balance", callback_data: "airdrop:balance" }]] },
  });
}

async function submitTask(env, chatId, userId, language, taskKey, proof, proofImageFileId = null) {
  const send = (en, ar) => telegram(env, "sendMessage", { chat_id: chatId, text: language === "ar" ? ar : en, reply_markup: menu(language) });
  if (taskKey === "official_channel" || taskKey === "community_group") {
    const destination = taskKey === "official_channel" ? env.SOBYA_CHANNEL_ID : env.SOBYA_GROUP_ID;
    if (!destination) return send("This task is temporarily unavailable.", "هذه المهمة غير متاحة مؤقتاً.");
    if (!await verifyMembership(env, destination, userId)) return send("Membership not verified. Join first, then retry /tasks.", "لم يتم التحقق من العضوية. انضم أولاً ثم أعد المحاولة.");
    const result = await claimTask(env, userId, taskKey, "telegram_membership", true);
    if (result.error === "already_submitted") return send("This task is already recorded.", "تم تسجيل المهمة مسبقاً.");
    if (result.error === "budget_exhausted") return send("The core campaign budget is exhausted.", "تم استنفاد مخصص المهام.");
    return send(`Verified: ${result.reward} SOBY added to approved balance, awaiting manual payout.`, `تم التحقق وإضافة ${result.reward} SOBY إلى رصيدك المعتمد بانتظار التحويل اليدوي.`);
  }
  if (taskKey === "wallet") {
    if (!/^0x[0-9a-fA-F]{40}$/.test(proof || "")) return send("Use: /submit wallet 0xYourEVMAddress", "استخدم: /submit wallet 0xعنوان_محفظتك");
    const priorClaim = await env.DB.prepare("SELECT status FROM airdrop_task_claims WHERE telegram_user_id=? AND task_key='wallet'").bind(userId).first();
    if (priorClaim) return send("Your wallet task is already recorded. Contact support if you need to correct your address.", "تم تسجيل مهمة المحفظة مسبقاً. تواصل مع الدعم إذا احتجت إلى تصحيح العنوان.");
    try {
      await env.DB.prepare("UPDATE airdrop_participants SET wallet_address=?,updated_at=? WHERE telegram_user_id=?")
        .bind(proof.toLowerCase(), Math.floor(Date.now()/1000), userId).run();
    } catch { return send("That wallet is already linked to another participant.", "هذه المحفظة مرتبطة بمشارك آخر."); }
    const result = await claimTask(env, userId, taskKey, proof, true);
    if (result.error === "already_submitted") return send("Your wallet task is already recorded.", "تم تسجيل مهمة المحفظة مسبقاً.");
    if (result.error === "budget_exhausted") return send("The core campaign budget is exhausted.", "تم استنفاد مخصص المهام.");
    return send("Wallet saved. 1 SOBY added to approved balance, awaiting manual payout.", "تم حفظ المحفظة وإضافة 1 SOBY إلى رصيدك المعتمد بانتظار التحويل اليدوي.");
  }
  if (taskKey === "metamask_network") {
    if (!/^0x[0-9a-fA-F]{40}$/.test(proof || "")) return send("Send your wallet address and attach a MetaMask screenshot. Caption: /submit metamask_network 0xYourEVMAddress", "أرسل عنوان محفظتك وأرفق صورة من MetaMask. وصف الصورة: /submit metamask_network 0xعنوان_محفظتك");
    if (!proofImageFileId) return send("Please attach a screenshot showing SOBYA selected in MetaMask. Put your wallet address in the photo caption: /submit metamask_network 0xYourEVMAddress", "يرجى إرفاق صورة تظهر شبكة SOBYA مختارة في MetaMask، واكتب عنوان محفظتك في وصف الصورة: /submit metamask_network 0xعنوان_محفظتك");
    const proofRecord = JSON.stringify({ walletAddress: proof.toLowerCase(), telegramPhotoFileId: proofImageFileId });
    const result = await claimTask(env, userId, taskKey, proofRecord, false);
    if (result.error === "already_submitted") return send("This task was already submitted.", "سبق إرسال هذه المهمة.");
    await ownerClaimNotice(env,result.claimId,userId,taskKey,result.reward,proofRecord);
    return send("Screenshot and wallet address received. 5 SOBY pending owner review.", "تم استلام الصورة وعنوان المحفظة. مكافأة 5 SOBY قيد مراجعة المالك.");
  }
  if (!proof || proof.length < 4 || proof.length > 500) return send("Provide a proof URL or description (4–500 characters).", "أرسل رابط الإثبات أو وصفاً (4–500 حرف).");
  const result = await claimTask(env, userId, taskKey, proof, false);
  if (result.error === "already_submitted") return send("This task was already submitted.", "سبق إرسال هذه المهمة.");
  await ownerClaimNotice(env,result.claimId,userId,taskKey,result.reward,proof);
  return send(`Proof received. ${result.reward} SOBY pending owner review.`, `تم استلام الإثبات. مكافأة ${result.reward} SOBY قيد مراجعة المالك.`);
}


async function ownerClaimNotice(env,id,userId,task,reward,proof) {
 const p=await env.DB.prepare("SELECT telegram_username,wallet_address FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first()||{};
 let d={}; try{d=JSON.parse(proof||"")}catch{}
 const txt="SOBYA proof review\nClaim: "+id+"\nUser: "+userId+" (@"+(p.telegram_username||"—")+")\nTask: "+task+"\nReward: "+reward+" SOBY\nWallet: "+(d.walletAddress||p.wallet_address||"—");
 const kb={inline_keyboard:[[{text:"✅ Approve",callback_data:"owner:claim:approve:"+id},{text:"❌ Reject",callback_data:"owner:claim:reject:"+id}]]};
 const chat_id=String(env.TELEGRAM_OWNER_ID||""); if(!chat_id)return;
 if(d.telegramPhotoFileId) await telegram(env,"sendPhoto",{chat_id,photo:d.telegramPhotoFileId,caption:txt,reply_markup:kb});
 else await telegram(env,"sendMessage",{chat_id,text:txt+"\nProof: "+String(proof||"—").slice(0,700),reply_markup:kb});
}
async function withdrawRequest(env,chatId,userId,lang) {
 const send=(en,ar)=>telegram(env,"sendMessage",{chat_id:chatId,text:lang==="ar"?ar:en,reply_markup:menu(lang)});
 const p=await env.DB.prepare("SELECT wallet_address FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first();
 if(!p?.wallet_address)return send("Register your wallet first with /tasks.","سجّل محفظتك أولاً من /tasks.");
 const active=await env.DB.prepare("SELECT id FROM airdrop_withdrawal_requests WHERE telegram_user_id=? AND status IN ('pending','approved')").bind(userId).first();
 if(active)return send("You already have an active withdrawal request.","لديك طلب سحب قائم بالفعل.");
 const b=await env.DB.prepare("SELECT COALESCE(SUM(amount_soby),0) amount FROM airdrop_rewards WHERE telegram_user_id=? AND status='queued'").bind(userId).first();
 const amount=Number(b?.amount||0); if(!Number.isSafeInteger(amount)||amount<=0)return send("No approved balance is available.","لا يوجد رصيد معتمد متاح للسحب.");
 const id=crypto.randomUUID(),now=Math.floor(Date.now()/1000);
 await env.DB.prepare("INSERT INTO airdrop_withdrawal_requests (id,telegram_user_id,amount_soby,wallet_address,status,created_at,updated_at) VALUES (?,?,?,?,'pending',?,?)").bind(id,userId,amount,p.wallet_address,now,now).run();
 const u=await env.DB.prepare("SELECT telegram_username FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first()||{};
 await telegram(env,"sendMessage",{chat_id:String(env.TELEGRAM_OWNER_ID||""),text:"SOBYA withdrawal\nID: "+id+"\nUser: "+userId+" (@"+(u.telegram_username||"—")+")\nAmount: "+amount+" SOBY\nWallet: "+p.wallet_address,reply_markup:{inline_keyboard:[[{text:"✅ Approve",callback_data:"owner:withdraw:approve:"+id},{text:"❌ Reject",callback_data:"owner:withdraw:reject:"+id}]]}});
 return send("Your full approved balance request was sent for review. No automatic transfer occurs.","تم إرسال طلب سحب كامل رصيدك المعتمد للمراجعة. لا يوجد تحويل تلقائي.");
}
async function ownerAction(env,q,action) {
 if(String(q.from?.id||"")!==String(env.TELEGRAM_OWNER_ID||"")) {
  await telegram(env,"answerCallbackQuery",{callback_query_id:q.id,text:"Not authorized",show_alert:true});
  return;
 }
 const [,kind,decision,id]=action.split(":");
 const now=Math.floor(Date.now()/1000);
 if(!["approve","reject"].includes(decision))return;
 if(kind==="claim") {
  const c=await env.DB.prepare("SELECT c.telegram_user_id,c.task_key,t.reward_soby FROM airdrop_task_claims c JOIN airdrop_tasks t ON t.task_key=c.task_key WHERE c.id=? AND c.status='pending' AND t.enabled=1").bind(Number(id)).first();
  if(!c) {
   await telegram(env,"answerCallbackQuery",{callback_query_id:q.id,text:"Already reviewed",show_alert:true});
   return;
  }
  if(decision==="reject") {
   const r=await env.DB.prepare("UPDATE airdrop_task_claims SET status='rejected',reviewed_by='owner',reviewed_at=? WHERE id=? AND status='pending'").bind(now,Number(id)).run();
   if(!Number(r.meta?.changes||0))throw new Error("claim_already_reviewed");
  } else {
   const r=await env.DB.batch([
    env.DB.prepare("UPDATE airdrop_task_claims SET status='approved',reviewed_by='owner',reviewed_at=? WHERE id=? AND status='pending'").bind(now,Number(id)),
    env.DB.prepare("INSERT OR IGNORE INTO airdrop_rewards (telegram_user_id,reason,amount_soby,status,budget_bucket,created_at) SELECT telegram_user_id,?,?,'queued','core',? FROM airdrop_task_claims WHERE id=? AND status='approved'").bind("task:"+c.task_key,Number(c.reward_soby),now,Number(id))
   ]);
   if(!Number(r[0]?.meta?.changes||0))throw new Error("claim_already_reviewed");
   try { await qualifyReferralIfComplete(env,c.telegram_user_id,now); } catch {}
  }
  const lang=await getLanguage(env,c.telegram_user_id);
  await telegram(env,"sendMessage",{chat_id:c.telegram_user_id,text:lang==="ar"?(decision==="approve"?"تم قبول الإثبات وإضافة "+c.reward_soby+" SOBY إلى رصيدك المعتمد.":"تم رفض الإثبات."):(decision==="approve"?"Your proof was approved; "+c.reward_soby+" SOBY added to your approved balance.":"Your proof was rejected.")});
 } else if(kind==="withdraw") {
  const w=await env.DB.prepare("SELECT * FROM airdrop_withdrawal_requests WHERE id=? AND status='pending'").bind(id).first();
  if(!w) {
   await telegram(env,"answerCallbackQuery",{callback_query_id:q.id,text:"Already reviewed",show_alert:true});
   return;
  }
  const status=decision==="approve"?"approved":"rejected";
  const r=await env.DB.prepare("UPDATE airdrop_withdrawal_requests SET status=?,reviewed_at=?,updated_at=? WHERE id=? AND status='pending'").bind(status,now,now,id).run();
  if(!Number(r.meta?.changes||0))throw new Error("withdrawal_already_reviewed");
  const lang=await getLanguage(env,w.telegram_user_id);
  await telegram(env,"sendMessage",{chat_id:w.telegram_user_id,text:lang==="ar"?(decision==="approve"?"تمت الموافقة على طلب السحب. سيتم التحويل يدوياً.":"تم رفض طلب السحب."):(decision==="approve"?"Withdrawal approved. Payment will be made manually.":"Withdrawal rejected.")});
 }
 await telegram(env,"answerCallbackQuery",{callback_query_id:q.id,text:decision==="approve"?"Approved":"Rejected"});
}

async function recordWithdrawalPaid(env,userId,text) {
 if(String(userId)!==String(env.TELEGRAM_OWNER_ID||""))return false;
 const m=String(text).match(/^\/withdraw_paid(?:@\w+)?\s+([0-9a-f-]{36})\s+(0x[a-fA-F0-9]{64})$/);
 if(!m)return false;
 const id=m[1],tx=m[2].toLowerCase(),now=Math.floor(Date.now()/1000);
 const w=await env.DB.prepare("SELECT * FROM airdrop_withdrawal_requests WHERE id=? AND status='approved'").bind(id).first();
 if(!w)throw new Error("approved_withdrawal_not_found");
 const r=await env.DB.batch([
  env.DB.prepare("UPDATE airdrop_withdrawal_requests SET status='paid',transaction_hash=?,paid_at=?,updated_at=? WHERE id=? AND status='approved' AND NOT EXISTS (SELECT 1 FROM airdrop_withdrawal_requests WHERE transaction_hash=?) AND NOT EXISTS (SELECT 1 FROM airdrop_rewards WHERE transaction_hash=?) AND (SELECT COALESCE(SUM(amount_soby),0) FROM airdrop_rewards WHERE telegram_user_id=? AND status='queued')=(SELECT amount_soby FROM airdrop_withdrawal_requests WHERE id=?)").bind(tx,now,now,id,tx,tx,w.telegram_user_id,id),
  env.DB.prepare("UPDATE airdrop_rewards SET status='paid',paid_at=? WHERE telegram_user_id=? AND status='queued' AND EXISTS (SELECT 1 FROM airdrop_withdrawal_requests WHERE id=? AND status='paid' AND transaction_hash=?)").bind(now,w.telegram_user_id,id,tx)
 ]);
 if(!Number(r[0]?.meta?.changes||0))throw new Error("withdrawal_balance_changed_tx_reused_or_not_approved");
 const lang=await getLanguage(env,w.telegram_user_id);
 await telegram(env,"sendMessage",{chat_id:w.telegram_user_id,text:lang==="ar"?"تم تسجيل التحويل. رقم المعاملة: "+tx:"Payout recorded. Transaction: "+tx});
 return true;
}

export async function handleTelegramWebhook(request, env) {
  if (!env.DB) return response({ error: "database_not_configured" }, 503);
  // Normalize surrounding whitespace without logging or exposing either secret.
  const expected = String(env.TELEGRAM_WEBHOOK_SECRET || "").trim();
  const supplied = String(request.headers.get("X-Telegram-Bot-Api-Secret-Token") || "").trim();
  if (!expected || supplied !== expected) return response({ error: "unauthorized" }, 401);

  let update;
  try { update = await request.json(); }
  catch { return response({ error: "invalid_json" }, 400); }

  try {
    // Retry any referral qualification that may have been deferred by a transient
    // database error after the participant's final task was recorded.
    // Referral maintenance is best-effort and must never prevent the bot from
    // answering a normal command. Keep it isolated from the main update path.
    try {
      const actorId = (update?.message?.chat?.type === "private" ? update.message.from?.id : undefined)
        ?? update?.callback_query?.from?.id;
      if (actorId !== undefined && actorId !== null) {
        const actorUserId = String(actorId);
        const actor = await env.DB.prepare(
          "SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?"
        ).bind(actorUserId).first();
        if (actor) {
          await qualifyReferralIfComplete(env, actorUserId, Math.floor(Date.now() / 1000));
        }
      }
    } catch (error) {
      // A referral retry is non-critical; record a generic marker without user data.
      console.warn("telegram_referral_maintenance_skipped", {
        error_name: String(error?.name || "Error").slice(0, 40),
      });
    }

    if (update?.message?.from && update.message.chat?.id && update.message.chat.type === "private") {
      const from = update.message.from;
      const chatId = update.message.chat.id;
      const text = String(update.message.text || update.message.caption || "").trim();
      const photos = Array.isArray(update.message.photo) ? update.message.photo : [];
      const proofImageFileId = photos.length ? photos[photos.length - 1].file_id : null;
      const match = text.match(/^\/start(?:\s+([^\s]+))?/);
      if (match) {
        const { userId, isNew } = await registerParticipant(env, from, match[1] || null);
        const language = await getLanguage(env, userId);
        const welcome = language === "ar"
          ? `أهلاً بك في SOBYA Airdrop 💎\n\n${isNew ? "تم تسجيلك بنجاح." : "أنت مسجل بالفعل."}\n\nأكمل المهام واجمع مكافآت SOBY. تتم مراجعة المكافآت ثم تحويلها يدوياً.`
          : `Welcome to SOBYA Airdrop 💎\n\n${isNew ? "You are registered successfully." : "You are already registered."}\n\nComplete tasks to earn SOBY rewards. Rewards are reviewed and paid manually.`;
        await telegram(env, "sendMessage", { chat_id: chatId, text: welcome, reply_markup: menu(language) });
      } else if (/^\/tasks(?:@\w+)?$/.test(text)) {
        const userId = String(from.id);
        const exists = await env.DB.prepare("SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first();
        if (exists) await showTasks(env, chatId, userId, await getLanguage(env, userId));
      } else if (/^\/submit(?:@\w+)?\s+/.test(text)) {
        const userId = String(from.id);
        const exists = await env.DB.prepare("SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first();
        const submission = text.match(/^\/submit(?:@\w+)?\s+([a-z_]+)\s+([\s\S]+)$/);
        if (!exists) await telegram(env, "sendMessage", { chat_id: chatId, text: "Please use /start first." });
        else if (!submission) await telegram(env, "sendMessage", { chat_id: chatId, text: "Usage: /submit task_key proof" });
        else if (["wallet","sobya_proof","invoice_proof","metamask_network"].includes(submission[1])) {
          await submitTask(env, chatId, userId, await getLanguage(env, userId), submission[1], submission[2].trim(), proofImageFileId);
        } else await telegram(env, "sendMessage", { chat_id: chatId, text: "Unknown task. Use /tasks." });
      } else if (/^\/withdraw(?:@\w+)?$/.test(text)) {
        const userId=String(from.id);
        const exists=await env.DB.prepare("SELECT telegram_user_id FROM airdrop_participants WHERE telegram_user_id=?").bind(userId).first();
        if(!exists)await telegram(env,"sendMessage",{chat_id:chatId,text:"Please use /start first."});
        else await withdrawRequest(env,chatId,userId,await getLanguage(env,userId));
      } else if (/^\/withdraw_paid(?:@\w+)?\s+/.test(text)) {
        if(String(from.id)!==String(env.TELEGRAM_OWNER_ID||""))await telegram(env,"sendMessage",{chat_id:chatId,text:"Not authorized."});
        else if(await recordWithdrawalPaid(env,from.id,text))await telegram(env,"sendMessage",{chat_id:chatId,text:"Withdrawal payment recorded."});
        else await telegram(env,"sendMessage",{chat_id:chatId,text:"Usage: /withdraw_paid REQUEST_UUID 0xTRANSACTION_HASH"});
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

      if(action.startsWith("owner:claim:")||action.startsWith("owner:withdraw:")){await ownerAction(env,query,action);
      } else if (action === "airdrop:language") {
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
      } else if (action === "airdrop:withdraw" && participant) {
        await withdrawRequest(env, chatId, userId, await getLanguage(env, userId));
      } else if (action === "airdrop:tasks" && participant) {
        await showTasks(env, chatId, userId, await getLanguage(env, userId));
      } else if (action.startsWith("airdrop:verify:") && participant) {
        const taskKey = action.slice("airdrop:verify:".length);
        if (taskKey === "official_channel" || taskKey === "community_group") {
          await submitTask(env, chatId, userId, await getLanguage(env, userId), taskKey, "check");
        }
      } else if (action.startsWith("airdrop:task:") && participant) {
        const taskKey = action.slice("airdrop:task:".length);
        const language = await getLanguage(env, userId);
        const hints = {
          wallet: ["Send: /submit wallet 0xYourEVMAddress", "أرسل: /submit wallet 0xعنوان_محفظتك"],
          metamask_network: [
            ["💎 Add SOBYA to MetaMask", "1) Open MetaMask and its network selector.", "2) Choose Add network, then Add a network manually.", "3) Enter: Network Name: SOBYA; JSON-RPC URL: https://sobya-evm-rpc.nodesafe-dapp.xyz; Chain ID: 357812033857; Currency Symbol: SOBY; Block Explorer: https://explorer.nodesafe-app.xyz/sobya.", "4) Save and select SOBYA.", "5) Send a screenshot showing SOBYA selected, with your wallet address in the photo caption: /submit metamask_network 0xYourEVMAddress"].join("\n"), ["💎 إضافة شبكة SOBYA إلى MetaMask", "1) افتح MetaMask وقائمة الشبكات.", "2) اختر إضافة شبكة ثم إضافة شبكة يدوياً.", "3) أدخل الإعدادات: اسم الشبكة SOBYA؛ JSON-RPC: https://sobya-evm-rpc.nodesafe-dapp.xyz؛ Chain ID: 357812033857؛ رمز العملة SOBY؛ مستكشف الكتل: https://explorer.nodesafe-app.xyz/sobya.", "4) احفظ الإعدادات واختر SOBYA.", "5) أرسل صورة تظهر SOBYA مختارة، واكتب عنوان محفظتك في وصف الصورة: /submit metamask_network 0xعنوان_محفظتك"].join("\n")
          ]
        };
        const proofSuiteUrl = "https://snforem-cpu.github.io/sobya-chain/proof-suite/";
        if (taskKey === "sobya_proof" || taskKey === "invoice_proof") {
          const invoice = taskKey === "invoice_proof";
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar"
              ? (invoice
                ? "🧾 جرّب أداة SOBYA Invoice Proof:\n1) افتح المنصة من الزر أدناه.\n2) اختر قسم Invoice Proof وسجّل تجربة فاتورة تجريبية غير سرية.\n3) أرسل رابط معاملة التسجيل أو وصف التجربة باستخدام الأمر الموضح.\n\nلا تستخدم فاتورة حقيقية تحتوي بيانات خاصة."
                : "📄 جرّب أداة SOBYA Proof:\n1) افتح المنصة من الزر أدناه.\n2) اختر ملفاً تجريبياً غير حساس وسجّل بصمته.\n3) أرسل رابط معاملة التسجيل أو وصف التجربة باستخدام الأمر الموضح.")
              : (invoice
                ? "🧾 Try SOBYA Invoice Proof:\n1) Open the platform using the button below.\n2) Choose Invoice Proof and register a non-sensitive sample invoice.\n3) Submit the transaction link or a short description of your test using the command below.\n\nDo not use a real invoice containing private information."
                : "📄 Try SOBYA Proof:\n1) Open the platform using the button below.\n2) Choose a non-sensitive sample file and register its fingerprint.\n3) Submit the transaction link or a short description of your test using the command below."),
            reply_markup: {
              inline_keyboard: [[{
                text: language === "ar" ? (invoice ? "فتح أداة إثبات الفواتير" : "فتح أداة إثبات الملفات") : (invoice ? "Open Invoice Proof" : "Open SOBYA Proof"),
                url: invoice ? `${proofSuiteUrl}#invoice-register` : `${proofSuiteUrl}#file`
              }]]
            }
          });
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar"
              ? `بعد التجربة أرسل: /submit ${taskKey} رابط_المعاملة_أو_وصف_التجربة`
              : `After testing, send: /submit ${taskKey} transaction_link_or_test_description`
          });
        } else if (taskKey === "official_channel" || taskKey === "community_group") {
          const isChannel = taskKey === "official_channel";
          const destination = isChannel ? env.SOBYA_CHANNEL_ID : env.SOBYA_GROUP_ID;
          const joinUrl = telegramJoinUrl(destination);
          if (!joinUrl) {
            await telegram(env, "sendMessage", {
              chat_id: chatId,
              text: language === "ar"
                ? "رابط الانضمام غير متاح حالياً. يرجى المحاولة لاحقاً."
                : "The join link is currently unavailable. Please try again later.",
            });
          } else {
            await telegram(env, "sendMessage", {
              chat_id: chatId,
              text: language === "ar"
                ? (isChannel
                  ? "📢 مهمة الانضمام إلى قناة SOBYA الرسمية\n\n1) اضغط «الانضمام إلى القناة».\n2) بعد الانضمام، ارجع إلى البوت واضغط «تحقق من الانضمام».\n\nالمكافأة: 1 SOBY."
                  : "👥 مهمة الانضمام إلى مجموعة SOBYA\n\n1) اضغط «الانضمام إلى المجموعة».\n2) بعد الانضمام، ارجع إلى البوت واضغط «تحقق من الانضمام».\n\nالمكافأة: 1 SOBY.")
                : (isChannel
                  ? "📢 Join the official SOBYA channel\n\n1) Tap “Join channel”.\n2) Return here and tap “Verify membership”.\n\nReward: 1 SOBY."
                  : "👥 Join the SOBYA community group\n\n1) Tap “Join group”.\n2) Return here and tap “Verify membership”.\n\nReward: 1 SOBY."),
              reply_markup: {
                inline_keyboard: [
                  [{ text: language === "ar" ? (isChannel ? "الانضمام إلى القناة" : "الانضمام إلى المجموعة") : (isChannel ? "Join channel" : "Join group"), url: joinUrl }],
                  [{ text: language === "ar" ? "تحقق من الانضمام" : "Verify membership", callback_data: `airdrop:verify:${taskKey}` }],
                ],
              },
            });
          }
        } else if (hints[taskKey]) {
          await telegram(env, "sendMessage", { chat_id: chatId, text: hints[taskKey][language === "ar" ? 1 : 0] });
        }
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
          const referrals = await getReferralSummary(env, userId);
          const referralTotal = referrals.awaiting + referrals.paid;
          await telegram(env, "sendMessage", {
            chat_id: chatId,
            text: language === "ar"
              ? `🎁 رابط دعوتك إلى SOBYA Airdrop:\n${link}\n\n👥 الإحالات الناجحة: ${referrals.successful}\n⌛ إحالات قيد إكمال المهام: ${referrals.pending}\n💎 مكافآت الإحالات: ${referralTotal} SOBY\n⏳ بانتظار التحويل: ${referrals.awaiting} SOBY\n💸 تم تحويلها: ${referrals.paid} SOBY\n\nتحصل أنت وصديقك على 10 SOBY لكل إحالة بعد إكمال جميع المهام واجتياز التحقق.`
              : `🎁 Your SOBYA Airdrop invite link:\n${link}\n\n👥 Successful referrals: ${referrals.successful}\n⌛ Referrals still completing tasks: ${referrals.pending}\n💎 Referral rewards: ${referralTotal} SOBY\n⏳ Awaiting payout: ${referrals.awaiting} SOBY\n💸 Paid: ${referrals.paid} SOBY\n\nYou and your friend each receive 10 SOBY after all tasks are completed and verified.`,
            reply_markup: menu(language),
          });
        }
      }
      await telegram(env, "answerCallbackQuery", { callback_query_id: query.id });
    }

    return response({ ok: true });
  } catch (error) {
    // Keep provider details and secrets out of Telegram responses. Log only a
    // bounded, redacted diagnostic so production failures can be identified.
    const errorName = String(error?.name || "Error").slice(0, 40);
    const errorMessage = String(error?.message || "unknown_error")
      .replace(/\b\d{8,}:[A-Za-z0-9_-]{20,}\b/g, "[redacted]")
      .replace(/(secret|token|password)\s*[:=]\s*[^\s,;]+/gi, "$1=[redacted]")
      .slice(0, 240);
    console.error("telegram_webhook_processing_failed", {
      error_name: errorName,
      error_message: errorMessage,
      update_id: Number.isSafeInteger(update?.update_id) ? update.update_id : null,
    });
    return response({ error: "webhook_processing_failed" }, 500);
  }
}
