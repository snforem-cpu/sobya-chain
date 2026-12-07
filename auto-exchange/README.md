# SOBYA Auto Exchange (isolated)

Independent project under `auto-exchange/`. It does not modify `buy/`, `dex/`, existing contracts, chain configuration, or live balances.

## Wallet and networks
- Inventory EVM address: `0xebdb899fFE84a89e1d576964b640491c135651AD`.
- Ethereum mainnet (chain ID 1): customer USDT deposit network.
- SOBYA EVM (chain ID 357812033857): SOBY payout network.
- Verified primary SOBYA EVM JSON-RPC: `https://sobya-evm-rpc.nodesafe-dapp.xyz`.
- Previous NodeSafe hostname `https://sobya-evm-rpc.nodesafe-app.xyz` is retained only as a read-only verifier fallback; it is not the selected primary.
- The same EVM address is used on both chains; balances and transactions are separate.

## Recorded commercial policy
- Current manually configured rate: **0.099967485680581341 USDT per SOBY**.
- The rate was set from the SOBYA DEX WSOBY/SUSD pool reference supplied by the project operator on 2026-12-07. It is a manually selected reference, not an automatically refreshed market feed.
- Exchange fee: 1% (100 bps), separate from network fees.
- Quote validity: 10 minutes. Every issued quote stores its own exact rate and payout amount for the full validity period.
- The rate is stored in the Auto Exchange D1 database. It does not read DEX reserves, a market oracle, TWAP, or any external SOBY price source.
- Confirmed buys, confirmed returns, elapsed time, and inventory changes do not alter the rate. Only the authenticated manual-price workflow can change it.
- The manual-price workflow is available through GitHub Actions → **Set SOBYA Auto Exchange Price**. It accepts a positive decimal with up to 18 places, updates the D1 price state, and mirrors the selected rate into `ledger.json` for audit.
- Ethereum gas conversion for USDT refunds may still use the Chainlink ETH/USD feed solely to calculate network costs; that feed is not used to determine the SOBY exchange rate.


## Durable quote requests and unique payment amounts
- Customers submit a GitHub Issue using `.github/ISSUE_TEMPLATE/auto-exchange-quote.yml`.
- GitHub Actions scans all open quote-request issues on each event and every five minutes.
- All four quote, payout, and refund workflows share one repository concurrency group, serializing every writer that updates `auto-exchange/ledger.json`.
- Issue number is the idempotency key: reprocessing the same issue cannot create a second quote.
- Each quote reserves a globally unused exact USDT atomic-unit amount. The small micro-USDT routing tail is included in the displayed quoted total; it is not a separate fee.
- Amounts remain reserved in the ledger even after expiry, so a late payment can never accidentally match a later customer's quote.
- Quotes are created with a ten-minute expiry starting when the worker actually issues the quote, not when the customer first opened the request.
- If an event run is coalesced or delayed, the scheduled full-queue scan recovers open requests. Failed ledger writes fail the workflow and leave the issue pending for retry.
- Quote notifications are idempotent using an order-specific marker in the issue comments.

The issue queue and committed JSON ledger are durable GitHub records. This is not a continuously available API: issuance waits for GitHub Actions and scheduled runs can be delayed. Customers must not assume instant quotes.

## Deposit matching core
`settlement.js` checks Ethereum chain ID, sender, deposit address, USDT contract, exact atomic amount, one unique open quote, quote validity, confirmation threshold, and transaction-hash/log-index replay protection. It returns `matched_paid_not_settled`; it does not sign or send SOBY.

## Reverse SOBY-return / USDT-refund flow
- Customers submit a separate GitHub Issue using `.github/ISSUE_TEMPLATE/auto-exchange-return.yml`.
- The return quote reserves a unique exact SOBY atomic amount, fixes the refund price for ten minutes, and calculates the USDT refund after the same 1% fee.
- The return worker scans confirmed native SOBY transfers to the inventory wallet on SOBYA EVM, matching exact sender, recipient, amount, chain, quote window, and transaction replay key.
- After two SOBYA confirmations, the worker estimates Ethereum gas, reads a fresh Chainlink ETH/USD mainnet price, converts the buffered gas cost into USDT atomic units, and deducts that network fee from the gross refund. It checks USDT inventory for the net amount and the separate ETH gas reserve, then reserves the Ethereum nonce in the GitHub ledger and sends the net USDT refund. If inventory or ETH gas is insufficient, the order remains in a retryable funding-wait state and resumes automatically on a later run after funds arrive; it does not reserve a nonce while waiting.
- It marks the return settled only after 12 Ethereum confirmations and an exact USDT `Transfer` event from the inventory wallet to the customer's quoted address; it does not change the manual rate.
- The return quote and refund workflows use GitHub Issues, GitHub Actions, and the same committed JSON ledger; they do not require a separate server.

## Operational activation state
- Both USDT → SOBY buying and SOBY → USDT returns use the same inventory wallet, the same `SOBYA_PAYOUT_PRIVATE_KEY`, and the same shared `tradingEnabled` / `payoutEnabled` activation gates.
- Both directions are enabled. Initial USDT purchases add USDT to the inventory wallet. A confirmed SOBY return is accepted and recorded; if USDT inventory or Ethereum gas is insufficient at refund time, the order remains in a retryable funding-wait state and is automatically retried after funds arrive. This avoids disabling the reverse route while ensuring no unfunded refund is falsely marked as paid.
- A read-only GitHub Actions preflight verified that the configured signing key is present and derives the configured inventory address. It also verified Ethereum chain ID 1 and SOBYA EVM chain ID 357812033857.
- At the preflight, the inventory wallet held 1,000,000 native SOBY, 0 USDT, and 0 ETH. The zero Ethereum balances do not block receiving USDT for initial purchases or sending native SOBY on SOBYA; they do block the reverse USDT refund route.
- Customers must request a fresh quote and send only the exact USDT amount to the quoted Ethereum address before the 10-minute expiry. Never send USDT without a valid quote. The payout worker requires 12 Ethereum confirmations, exact token/sender/recipient/amount matching, and replay protection.
- SOBY payouts wait for 2 SOBYA confirmations. Before broadcast, the worker estimates gas, deducts the buffered SOBYA network-fee budget from the gross quoted SOBY payout, and requires the gross amount in the inventory wallet. The customer receives the net SOBY amount. A zero gas price is accepted for SOBYA because its RPC reports zero; negative fee values remain rejected.
- A successful confirmed SOBY payout records the receipt; it does not change the manually configured rate.
- The return worker uses the same shared activation gates and signing key as the SOBY payout worker. Insufficient USDT or Ethereum gas is handled by the retryable funding-wait state before nonce reservation; no refund is falsely marked complete.
- If execution stops after a payout/refund nonce is durably reserved or a transaction is broadcast, the order is held for manual reconciliation and is not blindly resent. Insufficient balances before nonce reservation are recorded as retryable funding-wait states.
- The private key is not placed in frontend files, Git history, or workflow output. The read-only preflight reports only whether its derived address matches; it never prints the key.
- No real-money end-to-end transfer has been performed yet; the first accepted purchase will be a live transaction. No paid contract, paid hosting, or new paid service is part of this design.

## Tests
Run `npm test` inside `auto-exchange/`. GitHub Actions tests cover quote allocation, settlement matching, pricing, payout gas-reserve and mocked payout lifecycle, SOBY-return matching, and mocked USDT-refund lifecycle. These deterministic tests do not verify live transaction execution or authorize real-money operation.
