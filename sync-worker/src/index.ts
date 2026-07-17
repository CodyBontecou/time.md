import { authenticate, requireOwner } from "./auth";
import { cleanupExpiredData } from "./cleanup";
import { hashSecret, randomSecret } from "./crypto";
import { errorResponse, HttpError, jsonResponse } from "./http";
import type { Env, SnapshotEnvelope } from "./types";
import {
  MAX_SPACE_CIPHERTEXT_BYTES,
  readJsonObject,
  requireDeviceId,
  requireLocalDay,
  requireRetainedLocalDay,
  requirePairingToken,
  requirePlatform,
  requireSnapshotEnvelope,
  requireSpaceId,
} from "./validation";

interface DeviceRow {
  device_id: string;
  platform: string;
  last_seen_at: number;
  revoked_at: number | null;
}

interface SnapshotRow {
  schema_name: SnapshotEnvelope["schema"];
  version: 1;
  algorithm: SnapshotEnvelope["algorithm"];
  key_version: number;
  local_day: string;
  device_id: string;
  source_platform: string;
  nonce: string;
  ciphertext: string;
}

function nowSeconds(): number {
  return Math.floor(Date.now() / 1000);
}

function isoTime(epochSeconds: number): string {
  return new Date(epochSeconds * 1000).toISOString();
}

async function createSpace(request: Request, env: Env): Promise<Response> {
  if (!env.SYNC_RATE_LIMITER) {
    throw new HttpError(503, "rate_limiter_unavailable", "Sync relay is not configured for space creation");
  }
  const clientAddress = request.headers.get("CF-Connecting-IP") ?? "unknown";
  const rateLimit = await env.SYNC_RATE_LIMITER.limit({ key: `create-space:${clientAddress}` });
  if (!rateLimit.success) {
    throw new HttpError(429, "rate_limited", "Too many sync spaces were created from this network");
  }

  const body = await readJsonObject(request);
  const deviceId = requireDeviceId(body.deviceId);
  const platform = requirePlatform(body.platform);
  if (platform !== "macos") {
    throw new HttpError(400, "invalid_owner_platform", "A sync space must be created by macOS");
  }
  const spaceId = crypto.randomUUID();
  const credential = randomSecret();
  const credentialHash = await hashSecret(credential);
  const now = nowSeconds();

  await env.SYNC_DB.batch([
    env.SYNC_DB.prepare(
      "INSERT INTO sync_spaces (space_id, owner_device_id, created_at) VALUES (?, ?, ?)",
    ).bind(spaceId, deviceId, now),
    env.SYNC_DB.prepare(
      `INSERT INTO sync_devices
       (space_id, device_id, platform, credential_hash, created_at, last_seen_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
    ).bind(spaceId, deviceId, platform, credentialHash, now, now),
  ]);

  return jsonResponse({ spaceId, deviceId, credential }, 201);
}

async function createPairingToken(request: Request, env: Env): Promise<Response> {
  const device = await authenticate(request, env);
  requireOwner(device);
  const rateLimit = await env.SYNC_RATE_LIMITER.limit({ key: `pairing-token:${device.spaceId}` });
  if (!rateLimit.success) {
    throw new HttpError(429, "rate_limited", "Too many pairing codes were requested for this sync space");
  }
  const pairingToken = randomSecret();
  const tokenHash = await hashSecret(pairingToken);
  const now = nowSeconds();
  const expiresAt = now + 10 * 60;

  await env.SYNC_DB.prepare(
    `INSERT INTO sync_pairing_tokens
     (token_id, space_id, token_hash, created_by_device_id, created_at, expires_at)
     VALUES (?, ?, ?, ?, ?, ?)`,
  ).bind(crypto.randomUUID(), device.spaceId, tokenHash, device.deviceId, now, expiresAt).run();

  return jsonResponse({ pairingToken, expiresAt: isoTime(expiresAt) }, 201);
}

async function addDevice(request: Request, env: Env): Promise<Response> {
  const body = await readJsonObject(request);
  const spaceId = requireSpaceId(body.spaceId);
  const pairingToken = requirePairingToken(body.pairingToken);
  const deviceId = requireDeviceId(body.deviceId);
  const platform = requirePlatform(body.platform);
  if (platform !== "android") {
    throw new HttpError(400, "invalid_paired_platform", "Only Android devices can join this sync space");
  }
  const owner = await env.SYNC_DB.prepare(
    "SELECT owner_device_id FROM sync_spaces WHERE space_id = ?",
  ).bind(spaceId).first<{ owner_device_id: string }>();
  if (!owner) {
    throw new HttpError(401, "invalid_pairing_token", "Pairing token is invalid, expired, or already used");
  }
  if (deviceId === owner.owner_device_id) {
    throw new HttpError(400, "owner_device_id", "Android deviceId cannot replace the Mac owner");
  }
  const existingDevice = await env.SYNC_DB.prepare(
    "SELECT 1 AS found FROM sync_devices WHERE space_id = ? AND device_id = ?",
  ).bind(spaceId, deviceId).first<{ found: number }>();
  if (!existingDevice) {
    const deviceCount = await env.SYNC_DB.prepare(
      "SELECT COUNT(*) AS count FROM sync_devices WHERE space_id = ?",
    ).bind(spaceId).first<{ count: number }>();
    if (Number(deviceCount?.count ?? 0) >= 8) {
      throw new HttpError(409, "device_limit", "Sync space device-identity limit reached");
    }
  }

  const tokenHash = await hashSecret(pairingToken);
  const now = nowSeconds();

  const credential = randomSecret();
  const credentialHash = await hashSecret(credential);
  const results = await env.SYNC_DB.batch([
    env.SYNC_DB.prepare(
      `INSERT INTO sync_devices
       (space_id, device_id, platform, credential_hash, created_at, last_seen_at)
       SELECT ?, ?, ?, ?, ?, ?
         FROM sync_pairing_tokens
        WHERE space_id = ? AND token_hash = ?
          AND consumed_at IS NULL AND expires_at > ?
       ON CONFLICT(space_id, device_id) DO UPDATE SET
         platform = excluded.platform,
         credential_hash = excluded.credential_hash,
         created_at = excluded.created_at,
         last_seen_at = excluded.last_seen_at,
         revoked_at = NULL`,
    ).bind(
      spaceId,
      deviceId,
      platform,
      credentialHash,
      now,
      now,
      spaceId,
      tokenHash,
      now,
    ),
    env.SYNC_DB.prepare(
      `UPDATE sync_pairing_tokens
          SET consumed_at = ?, consumed_by_device_id = ?
        WHERE space_id = ? AND token_hash = ?
          AND consumed_at IS NULL AND expires_at > ?`,
    ).bind(now, deviceId, spaceId, tokenHash, now),
    // Slot replacement is in the same D1 transaction as token consumption.
    // Every cleanup statement is gated by the newly written credential, so an
    // invalid/reused token cannot revoke an existing Android identity.
    env.SYNC_DB.prepare(
      `DELETE FROM encrypted_daily_snapshots
        WHERE space_id = ? AND device_id = ?
          AND EXISTS (
            SELECT 1 FROM sync_devices candidate
             WHERE candidate.space_id = ? AND candidate.device_id = ?
               AND candidate.credential_hash = ? AND candidate.revoked_at IS NULL
          )`,
    ).bind(spaceId, deviceId, spaceId, deviceId, credentialHash),
    env.SYNC_DB.prepare(
      `UPDATE sync_devices SET revoked_at = ?
        WHERE space_id = ? AND platform = ? AND device_id <> ? AND revoked_at IS NULL
          AND EXISTS (
            SELECT 1 FROM sync_devices candidate
             WHERE candidate.space_id = ? AND candidate.device_id = ?
               AND candidate.credential_hash = ? AND candidate.revoked_at IS NULL
          )`,
    ).bind(now, spaceId, platform, deviceId, spaceId, deviceId, credentialHash),
    env.SYNC_DB.prepare(
      `DELETE FROM encrypted_daily_snapshots
        WHERE space_id = ? AND device_id IN (
          SELECT device_id FROM sync_devices
           WHERE space_id = ? AND platform = ? AND device_id <> ? AND revoked_at IS NOT NULL
        )
          AND EXISTS (
            SELECT 1 FROM sync_devices candidate
             WHERE candidate.space_id = ? AND candidate.device_id = ?
               AND candidate.credential_hash = ? AND candidate.revoked_at IS NULL
          )`,
    ).bind(spaceId, spaceId, platform, deviceId, spaceId, deviceId, credentialHash),
    // Reassert the winner so concurrent pairing transactions leave exactly one
    // active Android identity: whichever transaction commits last owns the slot.
    env.SYNC_DB.prepare(
      `UPDATE sync_devices SET revoked_at = NULL, last_seen_at = ?
        WHERE space_id = ? AND device_id = ? AND credential_hash = ?`,
    ).bind(now, spaceId, deviceId, credentialHash),
  ]);

  if (results[0].meta.changes !== 1 || results[1].meta.changes !== 1) {
    throw new HttpError(401, "invalid_pairing_token", "Pairing token is invalid, expired, or already used");
  }

  return jsonResponse({ spaceId, deviceId, credential }, 201);
}

async function listDevices(request: Request, env: Env): Promise<Response> {
  const device = await authenticate(request, env);
  const result = await env.SYNC_DB.prepare(
    `SELECT device_id, platform, last_seen_at, revoked_at
       FROM sync_devices WHERE space_id = ? ORDER BY created_at, device_id`,
  ).bind(device.spaceId).all<DeviceRow>();

  return jsonResponse({
    devices: result.results.map((row) => ({
      deviceId: row.device_id,
      platform: row.platform,
      lastSeen: isoTime(row.last_seen_at),
      revoked: row.revoked_at !== null,
    })),
  });
}

async function putSnapshot(
  request: Request,
  env: Env,
  routeLocalDay: string,
): Promise<Response> {
  const localDay = requireRetainedLocalDay(routeLocalDay);
  const device = await authenticate(request, env);
  const envelope = requireSnapshotEnvelope(await readJsonObject(request));

  if (envelope.localDay !== localDay) {
    throw new HttpError(400, "local_day_mismatch", "Envelope localDay must match the route");
  }
  if (envelope.sourceDeviceId !== device.deviceId || envelope.sourcePlatform !== device.platform) {
    throw new HttpError(403, "source_mismatch", "Envelope source must match the authenticated device");
  }

  const existingAndTotal = await env.SYNC_DB.prepare(
    `SELECT
       COALESCE(SUM(CAST(length(ciphertext) * 3 / 4 AS INTEGER)), 0) AS total_bytes,
       COALESCE(MAX(CASE WHEN device_id = ? AND local_day = ?
         THEN CAST(length(ciphertext) * 3 / 4 AS INTEGER) END), 0) AS existing_bytes
       FROM encrypted_daily_snapshots WHERE space_id = ?`,
  ).bind(device.deviceId, localDay, device.spaceId).first<{ total_bytes: number; existing_bytes: number }>();
  const decodedCiphertextBytes = Math.floor(envelope.ciphertext.length * 3 / 4);
  const projectedBytes = Number(existingAndTotal?.total_bytes ?? 0)
    - Number(existingAndTotal?.existing_bytes ?? 0)
    + decodedCiphertextBytes;
  if (projectedBytes > MAX_SPACE_CIPHERTEXT_BYTES) {
    throw new HttpError(413, "space_quota_exceeded", "Encrypted sync space storage quota exceeded");
  }

  const now = nowSeconds();
  await env.SYNC_DB.prepare(
    `INSERT INTO encrypted_daily_snapshots
     (space_id, device_id, local_day, schema_name, version, algorithm, key_version,
      source_platform, nonce, ciphertext, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(space_id, device_id, local_day) DO UPDATE SET
       schema_name = excluded.schema_name,
       version = excluded.version,
       algorithm = excluded.algorithm,
       key_version = excluded.key_version,
       source_platform = excluded.source_platform,
       nonce = excluded.nonce,
       ciphertext = excluded.ciphertext,
       updated_at = excluded.updated_at`,
  ).bind(
    device.spaceId,
    device.deviceId,
    localDay,
    envelope.schema,
    envelope.version,
    envelope.algorithm,
    envelope.keyVersion,
    envelope.sourcePlatform,
    envelope.nonce,
    envelope.ciphertext,
    now,
    now,
  ).run();

  return jsonResponse({ stored: true });
}

async function getSnapshots(
  request: Request,
  env: Env,
  routeLocalDay: string,
): Promise<Response> {
  const localDay = requireLocalDay(routeLocalDay);
  const device = await authenticate(request, env);
  const result = await env.SYNC_DB.prepare(
    `SELECT s.schema_name, s.version, s.algorithm, s.key_version, s.local_day,
            s.device_id, s.source_platform, s.nonce, s.ciphertext
       FROM encrypted_daily_snapshots s
       JOIN sync_devices d
         ON d.space_id = s.space_id AND d.device_id = s.device_id
      WHERE s.space_id = ? AND s.local_day = ? AND s.device_id <> ?
        AND d.revoked_at IS NULL
      ORDER BY s.device_id`,
  ).bind(device.spaceId, localDay, device.deviceId).all<SnapshotRow>();

  return jsonResponse({
    snapshots: result.results.map((row) => ({
      schema: row.schema_name,
      version: row.version,
      algorithm: row.algorithm,
      keyVersion: row.key_version,
      localDay: row.local_day,
      sourceDeviceId: row.device_id,
      sourcePlatform: row.source_platform,
      nonce: row.nonce,
      ciphertext: row.ciphertext,
    } satisfies SnapshotEnvelope)),
  });
}

async function deleteDevice(request: Request, env: Env, routeDeviceId: string): Promise<Response> {
  let decodedDeviceId: string;
  try {
    decodedDeviceId = decodeURIComponent(routeDeviceId);
  } catch {
    throw new HttpError(400, "invalid_device_id", "deviceId is invalid");
  }
  const targetDeviceId = requireDeviceId(decodedDeviceId);
  const device = await authenticate(request, env);
  if (targetDeviceId !== device.deviceId) requireOwner(device);
  if (targetDeviceId === device.ownerDeviceId) {
    throw new HttpError(409, "owner_device", "Delete the sync space instead of revoking its owner");
  }

  const now = nowSeconds();
  const results = await env.SYNC_DB.batch([
    env.SYNC_DB.prepare(
      "UPDATE sync_devices SET revoked_at = ? WHERE space_id = ? AND device_id = ? AND revoked_at IS NULL",
    ).bind(now, device.spaceId, targetDeviceId),
    env.SYNC_DB.prepare(
      "DELETE FROM encrypted_daily_snapshots WHERE space_id = ? AND device_id = ?",
    ).bind(device.spaceId, targetDeviceId),
  ]);
  if (results[0].meta.changes !== 1) {
    throw new HttpError(404, "device_not_found", "Active device was not found");
  }
  return jsonResponse({ revoked: true });
}

async function deleteCurrentSpace(request: Request, env: Env): Promise<Response> {
  const device = await authenticate(request, env);
  requireOwner(device);
  await env.SYNC_DB.prepare("DELETE FROM sync_spaces WHERE space_id = ?")
    .bind(device.spaceId).run();
  return jsonResponse({ deleted: true });
}

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const { pathname } = url;

  if (request.method === "POST" && pathname === "/v1/spaces") return createSpace(request, env);
  if (request.method === "POST" && pathname === "/v1/pairing-tokens") return createPairingToken(request, env);
  if (request.method === "POST" && pathname === "/v1/devices") return addDevice(request, env);
  if (request.method === "GET" && pathname === "/v1/devices") return listDevices(request, env);
  if (request.method === "DELETE" && pathname === "/v1/spaces/current") return deleteCurrentSpace(request, env);

  const deviceMatch = pathname.match(/^\/v1\/devices\/([^/]+)$/);
  if (deviceMatch && request.method === "DELETE") return deleteDevice(request, env, deviceMatch[1]);

  const snapshotMatch = pathname.match(/^\/v1\/snapshots\/([^/]+)$/);
  if (snapshotMatch && request.method === "PUT") return putSnapshot(request, env, snapshotMatch[1]);
  if (snapshotMatch && request.method === "GET") return getSnapshots(request, env, snapshotMatch[1]);

  throw new HttpError(404, "not_found", "Route not found");
}

export async function handleRequest(request: Request, env: Env): Promise<Response> {
  try {
    return await route(request, env);
  } catch (error) {
    return errorResponse(error);
  }
}

export default {
  fetch: handleRequest,
  scheduled(_controller: ScheduledController, env: Env, context: ExecutionContext): void {
    context.waitUntil(cleanupExpiredData(env));
  },
} satisfies ExportedHandler<Env>;
