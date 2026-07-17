export interface Env {
  SYNC_DB: D1Database;
  SYNC_RATE_LIMITER: RateLimit;
}

export interface AuthenticatedDevice {
  spaceId: string;
  deviceId: string;
  platform: string;
  ownerDeviceId: string;
}

export interface SnapshotEnvelope {
  schema: "tech.isolated.timemd.encrypted-daily-snapshot.v1";
  version: 1;
  algorithm: "A256GCM";
  keyVersion: number;
  localDay: string;
  sourceDeviceId: string;
  sourcePlatform: string;
  nonce: string;
  ciphertext: string;
}
