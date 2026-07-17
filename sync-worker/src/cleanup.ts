import type { Env } from "./types";
import { SNAPSHOT_RETENTION_DAYS } from "./validation";

export async function cleanupExpiredData(env: Env): Promise<void> {
  await env.SYNC_DB.batch([
    env.SYNC_DB.prepare(
      "DELETE FROM sync_pairing_tokens WHERE expires_at <= unixepoch()",
    ),
    env.SYNC_DB.prepare(
      `DELETE FROM encrypted_daily_snapshots
        WHERE local_day < date('now', '-${SNAPSHOT_RETENTION_DAYS} days')`,
    ),
    env.SYNC_DB.prepare(
      `DELETE FROM sync_devices
        WHERE revoked_at IS NOT NULL
          AND revoked_at < unixepoch('now', '-${SNAPSHOT_RETENTION_DAYS} days')`,
    ),
    env.SYNC_DB.prepare(
      `DELETE FROM sync_spaces
        WHERE NOT EXISTS (
          SELECT 1 FROM sync_devices
           WHERE sync_devices.space_id = sync_spaces.space_id
             AND last_seen_at >= unixepoch('now', '-${SNAPSHOT_RETENTION_DAYS} days')
        )`,
    ),
  ]);
}
