-- Owner-reviewed manual withdrawals for SOBYA Airdrop.
CREATE TABLE IF NOT EXISTS airdrop_withdrawal_requests (
  id TEXT PRIMARY KEY,
  telegram_user_id TEXT NOT NULL,
  amount_soby INTEGER NOT NULL CHECK (amount_soby > 0),
  wallet_address TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending','approved','rejected','paid')),
  transaction_hash TEXT,
  created_at INTEGER NOT NULL,
  reviewed_at INTEGER,
  paid_at INTEGER,
  updated_at INTEGER NOT NULL,
  FOREIGN KEY (telegram_user_id) REFERENCES airdrop_participants(telegram_user_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_airdrop_withdrawal_active_user
ON airdrop_withdrawal_requests(telegram_user_id)
WHERE status IN ('pending','approved');
CREATE UNIQUE INDEX IF NOT EXISTS idx_airdrop_withdrawal_tx
ON airdrop_withdrawal_requests(transaction_hash)
WHERE transaction_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_airdrop_withdrawal_status
ON airdrop_withdrawal_requests(status, created_at);
