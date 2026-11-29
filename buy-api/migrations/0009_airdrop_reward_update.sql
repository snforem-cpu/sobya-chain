-- SOBYA Airdrop reward update.
-- Safe to apply after 0008 whether the original campaign rows are new or already present.
-- No token transfers are performed by this migration.

UPDATE airdrop_tasks SET reward_soby = 1 WHERE task_key IN (
  'registration',
  'official_channel',
  'community_group',
  'wallet',
  'sobya_proof',
  'invoice_proof'
);

-- SOBYA Certificate was removed from the campaign. Keep the row only so any historical
-- foreign-key references remain valid; disabled tasks must never be shown or rewarded.
UPDATE airdrop_tasks
SET enabled = 0, reward_soby = 0
WHERE task_key = 'certificate';

INSERT INTO airdrop_tasks (task_key, title, reward_soby, verification_mode, enabled)
VALUES (
  'metamask_network',
  'Add the SOBYA network to MetaMask or a compatible wallet',
  5,
  'manual',
  1
)
ON CONFLICT(task_key) DO UPDATE SET
  title = excluded.title,
  reward_soby = excluded.reward_soby,
  verification_mode = excluded.verification_mode,
  enabled = excluded.enabled;
