# SOBYA Airdrop foundation

This directory documents the first backend slice for the SOBYA community reward campaign.
The implementation is intentionally staged: database records and task rules first, then
Telegram webhook handling and the owner review interface. No reward transfer is automated.

## Existing infrastructure

The project already has a Cloudflare Worker in `buy-api/` backed by the D1 database
`sobya-buy-db`. The Airdrop tables are added as migration `0008_airdrop.sql` to that
same database; existing manual purchase endpoints and tables remain unchanged.

## Campaign rules

| Task | Reward |
|---|---:|
| Start and register | 10 SOBY |
| Join official channel | 10 SOBY |
| Join community group | 10 SOBY |
| Submit a valid SOBYA EVM wallet | 20 SOBY |
| Try SOBYA Proof | 10 SOBY |
| Try SOBYA Invoice Proof | 10 SOBY |
| Try SOBYA Certificate | 10 SOBY |
| **Core tasks total** | **80 SOBY** |

A referral is eligible only after the invited participant completes and passes all
seven core tasks. At that point the inviter receives 10 SOBY and the new participant
receives 10 SOBY. A participant may earn referral bonuses for at most five qualified
referrals. The backend must enforce uniqueness by Telegram user ID and wallet address.

## Verification and payout safeguards

- Telegram membership is checked server-side through Telegram's Bot API. The bot must
  be present in the channel and group with permission to inspect membership.
- Wallet and service-task submissions are recorded for review; a wallet address is not
  proof of identity or proof that a paid service was genuinely used.
- Never request a seed phrase or private key. Never ask users to send tokens to claim.
- Referral links are bound to Telegram numeric user IDs, not editable usernames.
- Task claims and reward ledger entries are unique; rejected claims cannot be paid.
- The rewards ledger is an accounting queue only. An owner reviews each participant
  and sends SOBY manually from a dedicated distribution wallet after approval.
- Record the real transaction hash for every payment. Do not mark a reward paid before
  the transaction is confirmed on SOBYA.
- The initial campaign target is 100 participants. Core-task allocation is 8,000 SOBY.
  Referral rewards are additional and must be budgeted against the number of qualified
  referrals before the campaign opens.

## Deployment sequence

1. Apply `buy-api/migrations/0008_airdrop.sql` to the existing D1 database.
2. Configure Telegram bot token, webhook secret, official channel ID and group ID as
   Cloudflare Worker secrets/variables; never commit these values.
3. Implement and test the Telegram webhook and owner review endpoints.
4. Set the webhook with Telegram's `setWebhook` using the secret token.
5. Run a private end-to-end test with test accounts and no real payouts.
6. Open the public campaign only after membership checks, duplicate prevention,
   referral qualification and manual payout review have all passed.

The bot username is deliberately configuration, not hard-coded. Create/confirm it with
BotFather before configuring the public referral URL.
