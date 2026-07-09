CREATE TABLE IF NOT EXISTS accounts (
  user_id TEXT PRIMARY KEY,
  token_hash TEXT NOT NULL UNIQUE,
  created_at_ms INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS daily_usage (
  user_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  source TEXT NOT NULL,
  target_id TEXT NOT NULL,
  target_type TEXT NOT NULL,
  target_name TEXT,
  bundle_identifier TEXT,
  domain TEXT,
  local_date TEXT NOT NULL,
  duration_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  PRIMARY KEY (user_id, device_id, source, target_id, local_date),
  FOREIGN KEY (user_id) REFERENCES accounts(user_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_daily_usage_user_date ON daily_usage(user_id, local_date);
CREATE INDEX IF NOT EXISTS idx_daily_usage_user_source_date ON daily_usage(user_id, source, local_date);
