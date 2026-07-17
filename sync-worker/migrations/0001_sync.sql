PRAGMA foreign_keys = ON;

CREATE TABLE sync_spaces (
  space_id TEXT PRIMARY KEY,
  owner_device_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE sync_devices (
  space_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  platform TEXT NOT NULL,
  credential_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL,
  revoked_at INTEGER,
  PRIMARY KEY (space_id, device_id),
  FOREIGN KEY (space_id) REFERENCES sync_spaces(space_id) ON DELETE CASCADE
) STRICT;

CREATE INDEX sync_devices_credential_lookup
  ON sync_devices(space_id, device_id, credential_hash);

CREATE TRIGGER sync_devices_identity_quota
BEFORE INSERT ON sync_devices
WHEN NOT EXISTS (
  SELECT 1 FROM sync_devices
   WHERE space_id = NEW.space_id AND device_id = NEW.device_id
) AND (
  SELECT COUNT(*) FROM sync_devices WHERE space_id = NEW.space_id
) >= 8
BEGIN
  SELECT RAISE(ABORT, 'sync space device-identity quota exceeded');
END;

CREATE TABLE sync_pairing_tokens (
  token_id TEXT PRIMARY KEY,
  space_id TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_by_device_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  consumed_at INTEGER,
  consumed_by_device_id TEXT,
  FOREIGN KEY (space_id) REFERENCES sync_spaces(space_id) ON DELETE CASCADE,
  FOREIGN KEY (space_id, created_by_device_id)
    REFERENCES sync_devices(space_id, device_id) ON DELETE CASCADE
) STRICT;

CREATE INDEX sync_pairing_tokens_consume_lookup
  ON sync_pairing_tokens(space_id, token_hash, expires_at)
  WHERE consumed_at IS NULL;

CREATE TABLE encrypted_daily_snapshots (
  space_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  local_day TEXT NOT NULL,
  schema_name TEXT NOT NULL,
  version INTEGER NOT NULL,
  algorithm TEXT NOT NULL,
  key_version INTEGER NOT NULL,
  source_platform TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (space_id, device_id, local_day),
  FOREIGN KEY (space_id, device_id)
    REFERENCES sync_devices(space_id, device_id) ON DELETE CASCADE
) STRICT;

CREATE INDEX encrypted_daily_snapshots_day_lookup
  ON encrypted_daily_snapshots(space_id, local_day, device_id);

-- 50 MiB decoded ciphertext is at most 69,905,067 unpadded base64url chars.
-- The Worker preflights this quota for a useful API error; these triggers are
-- the race-safe backstop for concurrent writes.
CREATE TRIGGER encrypted_daily_snapshots_insert_quota
BEFORE INSERT ON encrypted_daily_snapshots
WHEN (
  SELECT COALESCE(SUM(length(ciphertext)), 0)
    - COALESCE((
        SELECT length(ciphertext) FROM encrypted_daily_snapshots
         WHERE space_id = NEW.space_id
           AND device_id = NEW.device_id
           AND local_day = NEW.local_day
      ), 0)
    + length(NEW.ciphertext)
    FROM encrypted_daily_snapshots
   WHERE space_id = NEW.space_id
) > 69905067
BEGIN
  SELECT RAISE(ABORT, 'sync space ciphertext quota exceeded');
END;

CREATE TRIGGER encrypted_daily_snapshots_update_quota
BEFORE UPDATE OF ciphertext ON encrypted_daily_snapshots
WHEN (
  SELECT COALESCE(SUM(length(ciphertext)), 0) - length(OLD.ciphertext) + length(NEW.ciphertext)
    FROM encrypted_daily_snapshots
   WHERE space_id = NEW.space_id
) > 69905067
BEGIN
  SELECT RAISE(ABORT, 'sync space ciphertext quota exceeded');
END;
