-- Telegram Airdrop user preferences. English is the default; Arabic is opt-in.
CREATE TABLE IF NOT EXISTS airdrop_user_preferences (
  telegram_user_id TEXT PRIMARY KEY,
  language TEXT NOT NULL DEFAULT 'en' CHECK (language IN ('en','ar')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  FOREIGN KEY (telegram_user_id) REFERENCES airdrop_participants(telegram_user_id)
);
