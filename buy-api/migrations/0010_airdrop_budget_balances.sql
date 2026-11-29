-- SOBYA Airdrop accounting: fixed campaign caps and participant balance views.
-- This migration records reward obligations only; it never transfers tokens.

ALTER TABLE airdrop_rewards
  ADD COLUMN budget_bucket TEXT NOT NULL DEFAULT 'core'
  CHECK (budget_bucket IN ('core', 'referral'));

CREATE TABLE IF NOT EXISTS airdrop_budget_limits (
  bucket TEXT PRIMARY KEY CHECK (bucket IN ('core', 'referral')),
  cap_soby INTEGER NOT NULL CHECK (cap_soby >= 0)
);

INSERT INTO airdrop_budget_limits (bucket, cap_soby) VALUES
  ('core', 11000),
  ('referral', 2000)
ON CONFLICT(bucket) DO UPDATE SET cap_soby = excluded.cap_soby;

-- Enforce the caps in SQLite itself so concurrent requests cannot overspend a bucket.
CREATE TRIGGER IF NOT EXISTS airdrop_rewards_budget_insert
BEFORE INSERT ON airdrop_rewards
WHEN NEW.status IN ('queued', 'paid')
BEGIN
  SELECT CASE
    WHEN NOT EXISTS (
      SELECT 1 FROM airdrop_budget_limits WHERE bucket = NEW.budget_bucket
    ) THEN RAISE(ABORT, 'airdrop_budget_bucket_missing')
    WHEN COALESCE((
      SELECT SUM(amount_soby) FROM airdrop_rewards
      WHERE budget_bucket = NEW.budget_bucket AND status IN ('queued', 'paid')
    ), 0) + NEW.amount_soby > (
      SELECT cap_soby FROM airdrop_budget_limits WHERE bucket = NEW.budget_bucket
    ) THEN RAISE(ABORT, 'airdrop_budget_exhausted')
  END;
END;

CREATE TRIGGER IF NOT EXISTS airdrop_rewards_budget_update
BEFORE UPDATE OF amount_soby, budget_bucket, status ON airdrop_rewards
WHEN NEW.status IN ('queued', 'paid')
BEGIN
  SELECT CASE
    WHEN NOT EXISTS (
      SELECT 1 FROM airdrop_budget_limits WHERE bucket = NEW.budget_bucket
    ) THEN RAISE(ABORT, 'airdrop_budget_bucket_missing')
    WHEN COALESCE((
      SELECT SUM(amount_soby) FROM airdrop_rewards
      WHERE budget_bucket = NEW.budget_bucket
        AND status IN ('queued', 'paid')
        AND id <> OLD.id
    ), 0) + NEW.amount_soby > (
      SELECT cap_soby FROM airdrop_budget_limits WHERE bucket = NEW.budget_bucket
    ) THEN RAISE(ABORT, 'airdrop_budget_exhausted')
  END;
END;

-- Pending task claims are shown separately from approved ledger entries.
CREATE VIEW IF NOT EXISTS airdrop_participant_balances AS
SELECT
  p.telegram_user_id,
  COALESCE((
    SELECT SUM(t.reward_soby)
    FROM airdrop_task_claims c
    JOIN airdrop_tasks t ON t.task_key = c.task_key
    WHERE c.telegram_user_id = p.telegram_user_id
      AND c.status = 'pending'
      AND t.enabled = 1
  ), 0) AS pending_review_soby,
  COALESCE((
    SELECT SUM(r.amount_soby) FROM airdrop_rewards r
    WHERE r.telegram_user_id = p.telegram_user_id AND r.status = 'queued'
  ), 0) AS approved_awaiting_payout_soby,
  COALESCE((
    SELECT SUM(r.amount_soby) FROM airdrop_rewards r
    WHERE r.telegram_user_id = p.telegram_user_id AND r.status = 'paid'
  ), 0) AS paid_soby
FROM airdrop_participants p;

CREATE VIEW IF NOT EXISTS airdrop_budget_usage AS
SELECT
  l.bucket,
  l.cap_soby,
  COALESCE(SUM(CASE WHEN r.status IN ('queued', 'paid') THEN r.amount_soby ELSE 0 END), 0)
    AS committed_soby,
  l.cap_soby - COALESCE(SUM(CASE WHEN r.status IN ('queued', 'paid') THEN r.amount_soby ELSE 0 END), 0)
    AS remaining_soby
FROM airdrop_budget_limits l
LEFT JOIN airdrop_rewards r ON r.budget_bucket = l.bucket
GROUP BY l.bucket, l.cap_soby;
