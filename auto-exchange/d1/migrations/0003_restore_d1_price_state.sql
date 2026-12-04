-- Restore the D1-owned Auto Exchange price state.
-- Migration 0002 removed this table when pricing temporarily moved to DEX TWAP.
-- Auto Exchange now reads its price from D1 again, so recreate the state row.
-- The opening price matches auto-exchange/ledger.json.
CREATE TABLE IF NOT EXISTS exchange_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  current_price_usdt_per_soby TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

INSERT OR IGNORE INTO exchange_state (id, current_price_usdt_per_soby, updated_at)
VALUES (1, '0.005', strftime('%Y-%m-%dT%H:%M:%fZ','now'));
