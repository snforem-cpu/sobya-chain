-- Prevent one SOBYA transaction from being recorded as payment for multiple rewards.
-- SQLite permits multiple NULL values, so unpaid rewards remain unaffected.
CREATE UNIQUE INDEX IF NOT EXISTS idx_airdrop_rewards_transaction_hash_unique
ON airdrop_rewards(transaction_hash)
WHERE transaction_hash IS NOT NULL;
