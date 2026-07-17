import { hashSecret } from "./crypto";
import { HttpError } from "./http";
import type { AuthenticatedDevice, Env } from "./types";

interface AuthRow {
  platform: string;
  owner_device_id: string;
}

const CREDENTIAL_PATTERN = /^[A-Za-z0-9_-]{43}$/;
const SPACE_ID_PATTERN = /^[0-9a-f-]{36}$/;
const DEVICE_ID_PATTERN = /^[A-Za-z0-9._:-]{1,128}$/;

export async function authenticate(request: Request, env: Env): Promise<AuthenticatedDevice> {
  const authorization = request.headers.get("Authorization");
  const spaceId = request.headers.get("X-TimeMD-Space-ID") ?? "";
  const deviceId = request.headers.get("X-TimeMD-Device-ID") ?? "";
  const match = authorization?.match(/^Bearer ([A-Za-z0-9_-]+)$/);

  if (
    !match ||
    !CREDENTIAL_PATTERN.test(match[1]) ||
    !SPACE_ID_PATTERN.test(spaceId) ||
    !DEVICE_ID_PATTERN.test(deviceId)
  ) {
    throw new HttpError(401, "unauthorized", "Authentication failed");
  }

  const credentialHash = await hashSecret(match[1]);
  const row = await env.SYNC_DB.prepare(
    `SELECT d.platform, s.owner_device_id
       FROM sync_devices d
       JOIN sync_spaces s ON s.space_id = d.space_id
      WHERE d.space_id = ? AND d.device_id = ?
        AND d.credential_hash = ? AND d.revoked_at IS NULL`,
  ).bind(spaceId, deviceId, credentialHash).first<AuthRow>();

  if (!row) throw new HttpError(401, "unauthorized", "Authentication failed");

  await env.SYNC_DB.prepare(
    "UPDATE sync_devices SET last_seen_at = ? WHERE space_id = ? AND device_id = ?",
  ).bind(Math.floor(Date.now() / 1000), spaceId, deviceId).run();

  return { spaceId, deviceId, platform: row.platform, ownerDeviceId: row.owner_device_id };
}

export function requireOwner(device: AuthenticatedDevice): void {
  if (device.deviceId !== device.ownerDeviceId) {
    throw new HttpError(403, "owner_required", "Only the space owner can perform this action");
  }
}
