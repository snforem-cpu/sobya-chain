-- Set the SOBYA Auto Exchange manually managed fixed quote rate.
-- The value is the user-approved SOBYA DEX pool reference supplied on 2026-12-07.
-- It is intentionally not refreshed from DEX reserves, an oracle, or TWAP.
UPDATE exchange_state
SET current_price_usdt_per_soby = '0.099967485680581341',
    updated_at = strftime('%Y-%m-%dT%H:%M:%fZ','now')
WHERE id = 1;
