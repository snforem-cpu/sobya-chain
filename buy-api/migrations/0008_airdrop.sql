-- SOBYA Airdrop: participant identity, task claims, referrals and auditable rewards.
-- Rewards are recorded only. This migration does not transfer tokens.
CREATE TABLE IF NOT EXISTS airdrop_participants (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  telegram_user_id TEXT NOT NULL UNIQUE,
  telegram_username TEXT,
  wallet_address TEXT COLLATE NOCASE UNIQUE,
  referred_by_telegram_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  CHECK (referred_by_telegram_id IS NULL OR referred_by_telegram_id <> telegram_user_id)
);

CREATE TABLE IF NOT EXISTS airdrop_tasks (
  task_key TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  reward_soby INTEGER NOT NULL CHECK (reward_soby >= 0),
  verification_mode TEXT NOT NULL CHECK (verification_mode IN ('automatic','manual')),
  enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0,1))
);

CREATE TABLE IF NOT EXISTS airdrop_task_claims (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  telegram_user_id TEXT NOT NULL,
  task_key TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending','approved','rejected')),
  proof_reference TEXT,
  reviewed_by TEXT,
  created_at INTEGER NOT NULL,
  reviewed_at INTEGER,
  UNIQUE (telegram_user_id, task_key),
  FOREIGN KEY (telegram_user_id) REFERENCES airdrop_participants(telegram_user_id),
  FOREIGN KEY (task_key) REFERENCES airdrop_tasks(task_key)
);

CREATE TABLE IF NOT EXISTS airdrop_referrals (
  invitee_telegram_id TEXT PRIMARY KEY,
  referrer_telegram_id TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending','qualified','rejected')),
  created_at INTEGER NOT NULL,
  qualified_at INTEGER,
  CHECK (invitee_telegram_id <> referrer_telegram_id),
  FOREIGN KEY (invitee_telegram_id) REFERENCES airdrop_participants(telegram_user_id),
  FOREIGN KEY (referrer_telegram_id) REFERENCES airdrop_participants(telegram_user_id)
);

CREATE TABLE IF NOT EXISTS airdrop_rewards (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  telegram_user_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  amount_soby INTEGER NOT NULL CHECK (amount_soby > 0),
  status TEXT NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','paid','cancelled')),
  transaction_hash TEXT,
  created_at INTEGER NOT NULL,
  paid_at INTEGER,
  UNIQUE (telegram_user_id, reason),
  FOREIGN KEY (telegram_user_id) REFERENCES airdrop_participants(telegram_user_id)
);

CREATE INDEX IF NOT EXISTS idx_airdrop_claims_status ON airdrop_task_claims(status, created_at);
CREATE INDEX IF NOT EXISTS idx_airdrop_referrals_referrer ON airdrop_referrals(referrer_telegram_id, status);
CREATE INDEX IF NOT EXISTS idx_airdrop_rewards_status ON airdrop_rewards(status, created_at);

INSERT OR IGNORE INTO airdrop_tasks (task_key,title,reward_soby,verification_mode) VALUES
 ('registration','Start the SOBYA Airdrop bot and register',10,'automatic'),
 ('official_channel','Join the official SOBYA Telegram channel',10,'automatic'),
 ('community_group','Join the SOBYA community group',10,'automatic'),
 ('wallet','Submit a SOBYA EVM wallet address',20,'automatic'),
 ('sobya_proof','Try SOBYA Proof',10,'manual'),
 ('invoice_proof','Try SOBYA Invoice Proof',10,'manual'),
 ('certificate','Try SOBYA Certificate',10,'manual');
