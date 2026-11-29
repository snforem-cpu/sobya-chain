# SOBYA Airdrop foundation

This directory documents the first backend slice for the SOBYA community reward campaign.
The implementation is intentionally staged: database records and task rules first, then
Telegram webhook handling and the owner review interface. No reward transfer is automated.

## Existing infrastructure

The project already has a Cloudflare Worker in `buy-api/` backed by the D1 database
`sobya-buy-db`. The Airdrop tables are added as migration `0008_airdrop.sql` to that
same database; existing manual purchase endpoints and tables remain unchanged.

## Campaign rules

| Task | Reward | Verification |
|---|---:|---|
| Start the SOBYA Airdrop bot and register | 1 SOBY | Automatic |
| Join the official SOBYA Telegram channel | 1 SOBY | Telegram membership check |
| Join the SOBYA community group | 1 SOBY | Telegram membership check |
| Submit a valid SOBYA EVM wallet address | 1 SOBY | Address-format validation |
| Try SOBYA Proof | 1 SOBY | Manual review |
| Try SOBYA Invoice Proof | 1 SOBY | Manual review |
| Add the SOBYA network to MetaMask or a compatible wallet | 5 SOBY | Proof and manual review |
| **Core tasks total** | **11 SOBY** | |

SOBYA Certificate has been removed from the campaign and must not be displayed as a task
or offered for rewards. The database task is disabled for compatibility with any existing
claim records.

A referral is eligible only after the invited participant completes and passes all seven
campaign tasks. At that point the inviter receives 1 SOBY and the new participant receives
an additional 1 SOBY. A participant may earn referral bonuses for at most five qualified
referrals. The backend must enforce uniqueness by Telegram user ID and wallet address.

## Participant reward balance

The bot must show each participant three separate balances:

- **Pending review:** the sum of rewards for submitted task claims that are still pending
  review. This is visible to the participant but is not yet an approved payable reward.
- **Approved / awaiting payout:** the sum of queued reward-ledger entries approved by
  the owner but not yet transferred. This is the participant's payable SOBY balance.
- **Paid:** the sum of rewards whose manual on-chain transfers have been confirmed and
  whose transaction hashes have been recorded.

A task claim must not become an approved reward merely because the participant submits
it. Manual tasks remain pending until the owner approves them. For automatic checks, the
bot may record a verified claim, but the reward is credited to the approved ledger only
once the applicable verification and campaign rules pass. Never create duplicate reward
entries for the same participant and reason.

When the owner manually sends SOBY, record the confirmed transaction hash and mark the
corresponding queued reward as paid. Until then, it remains in the approved / awaiting
payout balance. A pending or rejected claim must never be counted as paid. The bot must
make clear that displayed rewards are campaign credits, not tokens already held in the
participant's wallet; no automatic token transfers occur.

## Verification and payout safeguards

- Telegram membership is checked server-side through Telegram's Bot API. The bot must
  be present in the channel and group with permission to inspect membership.
- Wallet submissions are checked for valid EVM address format; an address is not proof
  of identity or proof of ownership.
- The network-addition task requires user-submitted proof and manual owner review. Do not
  claim that the bot can automatically inspect a user's external wallet configuration.
- Service-task submissions are recorded for review; do not approve them solely from a
  user-provided statement.
- Never request a seed phrase or private key. Never ask users to send tokens to claim.
- Referral links are bound to Telegram numeric user IDs, not editable usernames.
- Task claims and reward ledger entries are unique; rejected claims cannot be paid.
- The rewards ledger is an accounting queue only. An owner reviews each participant
  and sends SOBY manually from a dedicated distribution wallet after approval.
- Record the real transaction hash for every payment. Do not mark a reward paid before
  the transaction is confirmed on SOBYA.
- The approved campaign target is 1,000 participants. The total campaign budget is
  13,000 SOBY and is not reduced when per-task rewards are lowered to reach more users.
  Reserve 11,000 SOBY for core tasks (1,000 participants × 11 SOBY) and 2,000 SOBY
  for referral bonuses within the same campaign budget. Each qualified referral costs
  2 SOBY in total: 1 SOBY for the inviter and 1 SOBY for the invited participant.
  The 2,000-SOBY referral reserve can cover up to 1,000 qualified referrals, subject to
  the five-qualified-referrals-per-inviter limit. Track both allocations separately and
  stop accepting reward claims when the relevant allocation is exhausted. The previously
  documented 8,000-SOBY campaign allocation is superseded by this approved 13,000-SOBY
  budget; do not treat the 11,000-SOBY core-task allocation as the whole campaign budget.

## Deployment sequence

1. Apply migrations `0008_airdrop.sql` through `0011_airdrop_user_preferences.sql` to
   the existing D1 database in numerical order. Migration 0010 enforces the 11,000-SOBY
   core and 2,000-SOBY referral caps in SQLite and creates the participant-balance and
   budget-usage views. Migration 0011 stores each participant's language preference. Migration 0012 adds a database-enforced unique index for payout transaction hashes, preventing the same on-chain transaction from being recorded against two rewards.
2. Configure `TELEGRAM_BOT_TOKEN` and `TELEGRAM_WEBHOOK_SECRET` as Cloudflare Worker
   secrets; never commit either value. Set `TELEGRAM_BOT_USERNAME` as a Worker variable
   (without the `@`) so the bot can create personal invite links. Configure the official
   channel/group IDs before enabling membership checks in the task workflow.
3. The Telegram webhook supports `/start`, `/tasks`, `/submit`, `/balance`, and
   `/language`, with English/Arabic preference and personal referral links. Channel and
   group membership are checked with Telegram `getChatMember`; configure
   `SOBYA_CHANNEL_ID` and `SOBYA_GROUP_ID` as Worker variables. Wallet submission accepts
   an EVM address; Proof, Invoice Proof, and network-addition evidence remain pending
   until owner review. Verified automatic tasks enter the approved/manual-payout balance.
4. The owner dashboard is `airdrop/admin.html` (GitHub Pages path: `/sobya-chain/airdrop/admin.html`). It uses the existing manual-admin login and displays pending claims, campaign budget usage, queued rewards, and confirmed manual payout recording.
5. Owner API routes require the existing admin bearer session:
   - `GET /api/admin/airdrop/claims` lists pending claims.
   - `POST /api/admin/airdrop/review` accepts `{ claimId, decision: "approve"|"reject" }`.
   - `GET /api/admin/airdrop/rewards` lists queued/paid rewards and budget usage.
   - `POST /api/admin/airdrop/payout` accepts `{ rewardId, transactionHash }` after the
     owner has sent SOBY and independently confirmed the transaction on the SOBYA explorer.
   Approving the final task can qualify a referral, subject to five referrals per inviter
   and the referral budget cap. The API only records accounting; it never sends tokens.
6. Run `cd buy-api && npm test` for the webhook security tests, then set the webhook to
   the deployed Worker `/telegram/webhook` route using Telegram's `setWebhook`
   `secret_token` parameter.
7. Run private end-to-end tests with test accounts and no real payouts. Exercise each
   task, review approval/rejection, referral qualification, budget exhaustion, and manual
   payout recording before public launch.
8. Open the public campaign only after all verification, duplicate prevention, referral,
   budget, and payout tests have passed.

The bot username is deliberately configuration, not hard-coded. Create/confirm it with
BotFather before configuring the public referral URL.
