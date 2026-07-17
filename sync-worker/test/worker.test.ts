import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanupExpiredData } from "../src/cleanup";
import { hashSecret } from "../src/crypto";
import { handleRequest } from "../src/index";
import type { Env, SnapshotEnvelope } from "../src/types";
import { MAX_REQUEST_BODY_BYTES } from "../src/validation";
import { TestD1Database } from "./d1";

interface DeviceCredentials {
  spaceId: string;
  deviceId: string;
  credential: string;
}

interface PairingResponse {
  pairingToken: string;
  expiresAt: string;
}

const schema = "tech.isolated.timemd.encrypted-daily-snapshot.v1" as const;
const day = "2026-07-14";
const nonce = "AAAAAAAAAAAAAAAA";

function authHeaders(device: DeviceCredentials): Record<string, string> {
  return {
    Authorization: `Bearer ${device.credential}`,
    "X-TimeMD-Space-ID": device.spaceId,
    "X-TimeMD-Device-ID": device.deviceId,
  };
}

function envelope(
  device: DeviceCredentials,
  platform: string,
  ciphertext = "AAAAAAAAAAAAAAAAAAAAAA",
  localDay = day,
): SnapshotEnvelope {
  return {
    schema,
    version: 1,
    algorithm: "A256GCM",
    keyVersion: 1,
    localDay,
    sourceDeviceId: device.deviceId,
    sourcePlatform: platform,
    nonce,
    ciphertext,
  };
}

describe("sync worker", () => {
  let database: TestD1Database;
  let env: Env;

  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-07-14T12:00:00Z"));
    database = new TestD1Database();
    env = {
      SYNC_DB: database as unknown as D1Database,
      SYNC_RATE_LIMITER: { limit: vi.fn(async () => ({ success: true })) },
    };
  });

  afterEach(() => {
    vi.useRealTimers();
    database.close();
  });

  async function api(
    method: string,
    path: string,
    body?: unknown,
    headers: Record<string, string> = {},
  ): Promise<Response> {
    return handleRequest(new Request(`https://sync.test${path}`, {
      method,
      headers: {
        ...(body === undefined ? {} : { "Content-Type": "application/json" }),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    }), env);
  }

  async function json<T>(response: Response): Promise<T> {
    return response.json() as Promise<T>;
  }

  async function createSpace(deviceId = "mac-1", platform = "macos"): Promise<DeviceCredentials> {
    const response = await api("POST", "/v1/spaces", { deviceId, platform });
    expect(response.status).toBe(201);
    return json<DeviceCredentials>(response);
  }

  async function createPairing(owner: DeviceCredentials): Promise<PairingResponse> {
    const response = await api("POST", "/v1/pairing-tokens", undefined, authHeaders(owner));
    expect(response.status).toBe(201);
    return json<PairingResponse>(response);
  }

  async function pairDevice(
    owner: DeviceCredentials,
    deviceId: string,
    platform = "android",
  ): Promise<DeviceCredentials> {
    const pairing = await createPairing(owner);
    const response = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: pairing.pairingToken,
      deviceId,
      platform,
    });
    expect(response.status).toBe(201);
    return json<DeviceCredentials>(response);
  }

  it("creates a space while persisting only the credential hash", async () => {
    const response = await api("POST", "/v1/spaces", { deviceId: "mac-1", platform: "macos" });
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    const created = await json<DeviceCredentials>(response);
    expect(created.credential).toMatch(/^[A-Za-z0-9_-]{43}$/);

    const row = database.sqlite.prepare(
      "SELECT credential_hash FROM sync_devices WHERE space_id = ? AND device_id = ?",
    ).get(created.spaceId, created.deviceId) as { credential_hash: string };
    expect(row.credential_hash).toBe(await hashSecret(created.credential));
    expect(row.credential_hash).not.toBe(created.credential);

    const columns = database.sqlite.prepare("PRAGMA table_info(sync_devices)").all() as Array<{ name: string }>;
    expect(columns.map((column) => column.name)).not.toContain("credential");
  });

  it("requires all authentication factors and rejects header spoofing", async () => {
    const owner = await createSpace();
    const peer = await pairDevice(owner, "android-1");
    expect(peer.credential).not.toBe(owner.credential);
    const peerRow = database.sqlite.prepare(
      "SELECT credential_hash FROM sync_devices WHERE space_id = ? AND device_id = ?",
    ).get(peer.spaceId, peer.deviceId) as { credential_hash: string };
    expect(peerRow.credential_hash).toBe(await hashSecret(peer.credential));
    expect(peerRow.credential_hash).not.toBe(peer.credential);

    const missing = await api("GET", "/v1/devices");
    expect(missing.status).toBe(401);

    const wrongSecret = await api("GET", "/v1/devices", undefined, {
      ...authHeaders(owner),
      Authorization: `Bearer ${"A".repeat(43)}`,
    });
    expect(wrongSecret.status).toBe(401);

    const spoofedDevice = await api("GET", "/v1/devices", undefined, {
      ...authHeaders(owner),
      "X-TimeMD-Device-ID": peer.deviceId,
    });
    expect(spoofedDevice.status).toBe(401);

    const nonOwnerToken = await api("POST", "/v1/pairing-tokens", undefined, authHeaders(peer));
    expect(nonOwnerToken.status).toBe(403);
  });

  it("stores pairing-token hashes and enforces one-use and expiry", async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-07-14T12:00:00Z"));
    const owner = await createSpace();
    const pairing = await createPairing(owner);

    const tokenRow = database.sqlite.prepare(
      "SELECT token_hash FROM sync_pairing_tokens WHERE space_id = ?",
    ).get(owner.spaceId) as { token_hash: string };
    expect(tokenRow.token_hash).toBe(await hashSecret(pairing.pairingToken));
    expect(tokenRow.token_hash).not.toBe(pairing.pairingToken);
    expect(pairing.expiresAt).toBe("2026-07-14T12:10:00.000Z");

    const ownerCollision = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: pairing.pairingToken,
      deviceId: owner.deviceId,
      platform: "android",
    });
    expect(ownerCollision.status).toBe(400);
    expect((await api("GET", "/v1/devices", undefined, authHeaders(owner))).status).toBe(200);

    const first = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: pairing.pairingToken,
      deviceId: "android-1",
      platform: "android",
    });
    expect(first.status).toBe(201);

    const reused = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: pairing.pairingToken,
      deviceId: "android-2",
      platform: "android",
    });
    expect(reused.status).toBe(401);

    const expiring = await createPairing(owner);
    vi.advanceTimersByTime(10 * 60 * 1000);
    const expired = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: expiring.pairingToken,
      deviceId: "android-3",
      platform: "android",
    });
    expect(expired.status).toBe(401);
  });

  it("lists paired devices without returning secrets", async () => {
    const owner = await createSpace();
    const first = await pairDevice(owner, "android-1");

    const response = await api("GET", "/v1/devices", undefined, authHeaders(first));
    expect(response.status).toBe(200);
    const body = await response.text();
    const parsed = JSON.parse(body) as { devices: Array<Record<string, unknown>> };
    expect(parsed.devices.map((device) => device.deviceId).sort()).toEqual(
      [owner.deviceId, first.deviceId].sort(),
    );
    expect(parsed.devices.every((device) => typeof device.lastSeen === "string" && device.revoked === false)).toBe(true);
    expect(body).not.toContain(owner.credential);
    expect(body).not.toContain(first.credential);
    expect(body).not.toContain("credential_hash");
  });

  it("rejects source spoofing, route-day mismatch, and plaintext envelope fields", async () => {
    const owner = await createSpace();
    const peer = await pairDevice(owner, "android-1");

    const spoofedDevice = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      { ...envelope(peer, "android"), sourceDeviceId: owner.deviceId },
      authHeaders(peer),
    );
    expect(spoofedDevice.status).toBe(403);

    const spoofedPlatform = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      envelope(peer, "macos"),
      authHeaders(peer),
    );
    expect(spoofedPlatform.status).toBe(403);

    const dayMismatch = await api(
      "PUT",
      "/v1/snapshots/2026-07-13",
      envelope(peer, "android"),
      authHeaders(peer),
    );
    expect(dayMismatch.status).toBe(400);

    const plaintextField = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      { ...envelope(peer, "android"), totalSeconds: 1234 },
      authHeaders(peer),
    );
    expect(plaintextField.status).toBe(400);
    expect(database.sqlite.prepare("SELECT COUNT(*) AS count FROM encrypted_daily_snapshots").get()).toEqual({ count: 0 });
  });

  it("deterministically upserts snapshots and excludes the requesting device", async () => {
    const owner = await createSpace();
    const phone = await pairDevice(owner, "android-1");

    for (const [device, platform] of [[owner, "macos"], [phone, "android"]] as const) {
      const response = await api(
        "PUT",
        `/v1/snapshots/${day}`,
        envelope(device, platform),
        authHeaders(device),
      );
      expect(response.status).toBe(200);
    }

    const replacementCiphertext = "BBBBBBBBBBBBBBBBBBBBBB";
    const upsert = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      envelope(phone, "android", replacementCiphertext),
      authHeaders(phone),
    );
    expect(upsert.status).toBe(200);

    const count = database.sqlite.prepare(
      "SELECT COUNT(*) AS count FROM encrypted_daily_snapshots WHERE space_id = ? AND device_id = ? AND local_day = ?",
    ).get(owner.spaceId, phone.deviceId, day) as { count: number };
    expect(count.count).toBe(1);

    const ownerResponse = await api("GET", `/v1/snapshots/${day}`, undefined, authHeaders(owner));
    const ownerView = await json<{ snapshots: SnapshotEnvelope[] }>(ownerResponse);
    expect(ownerView.snapshots.map((snapshot) => snapshot.sourceDeviceId)).toEqual([phone.deviceId]);
    expect(ownerView.snapshots.find((snapshot) => snapshot.sourceDeviceId === phone.deviceId)?.ciphertext)
      .toBe(replacementCiphertext);

    const phoneResponse = await api("GET", `/v1/snapshots/${day}`, undefined, authHeaders(phone));
    const phoneView = await json<{ snapshots: SnapshotEnvelope[] }>(phoneResponse);
    expect(phoneView.snapshots.map((snapshot) => snapshot.sourceDeviceId)).toEqual([owner.deviceId]);
    expect(phoneView.snapshots.some((snapshot) => snapshot.sourceDeviceId === phone.deviceId)).toBe(false);
  });

  it("replaces a stale identity on the same platform and allows self-revocation", async () => {
    const owner = await createSpace();
    const oldPhone = await pairDevice(owner, "android-old");
    await api("PUT", `/v1/snapshots/${day}`, envelope(oldPhone, "android"), authHeaders(oldPhone));

    const firstCompanion = await pairDevice(owner, "android-companion-v1");
    expect((await api("GET", "/v1/devices", undefined, authHeaders(oldPhone))).status).toBe(401);
    expect(database.sqlite.prepare(
      "SELECT COUNT(*) AS count FROM encrypted_daily_snapshots WHERE space_id = ? AND device_id = ?",
    ).get(owner.spaceId, oldPhone.deviceId)).toEqual({ count: 0 });

    await api("PUT", `/v1/snapshots/${day}`, envelope(firstCompanion, "android"), authHeaders(firstCompanion));
    const rotatedCompanion = await pairDevice(owner, "android-companion-v1");
    expect((await api("GET", "/v1/devices", undefined, authHeaders(firstCompanion))).status).toBe(401);
    expect(database.sqlite.prepare(
      "SELECT COUNT(*) AS count FROM encrypted_daily_snapshots WHERE space_id = ? AND device_id = ?",
    ).get(owner.spaceId, rotatedCompanion.deviceId)).toEqual({ count: 0 });

    const devices = await json<{ devices: Array<{ deviceId: string; revoked: boolean }> }>(
      await api("GET", "/v1/devices", undefined, authHeaders(owner)),
    );
    expect(devices.devices.find((device) => device.deviceId === oldPhone.deviceId)?.revoked).toBe(true);
    expect(devices.devices.find((device) => device.deviceId === rotatedCompanion.deviceId)?.revoked).toBe(false);

    const revoked = await api(
      "DELETE",
      `/v1/devices/${encodeURIComponent(rotatedCompanion.deviceId)}`,
      undefined,
      authHeaders(rotatedCompanion),
    );
    expect(revoked.status).toBe(200);
    expect((await api("GET", "/v1/devices", undefined, authHeaders(rotatedCompanion))).status).toBe(401);
  });

  it("caps retained device identities per sync space", async () => {
    const owner = await createSpace();
    for (let index = 1; index <= 7; index += 1) {
      await pairDevice(owner, `android-${index}`);
    }
    const pairing = await createPairing(owner);
    const rejected = await api("POST", "/v1/devices", {
      spaceId: owner.spaceId,
      pairingToken: pairing.pairingToken,
      deviceId: "android-8",
      platform: "android",
    });
    expect(rejected.status).toBe(409);
    expect(database.sqlite.prepare(
      "SELECT COUNT(*) AS count FROM sync_devices WHERE space_id = ?",
    ).get(owner.spaceId)).toEqual({ count: 8 });
  });

  it("enforces request, ciphertext, nonce, calendar-date, and creation-rate limits", async () => {
    const owner = await createSpace();

    const oversizedHeader = await handleRequest(new Request("https://sync.test/v1/spaces", {
      method: "POST",
      headers: { "Content-Length": String(MAX_REQUEST_BODY_BYTES + 1) },
      body: "{}",
    }), env);
    expect(oversizedHeader.status).toBe(413);

    const oversizedCiphertext = "A".repeat(Math.ceil((512 * 1024 + 1) * 4 / 3));
    const oversized = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      envelope(owner, "macos", oversizedCiphertext),
      authHeaders(owner),
    );
    expect(oversized.status).toBe(413);

    const badNonce = await api(
      "PUT",
      `/v1/snapshots/${day}`,
      { ...envelope(owner, "macos"), nonce: "AAAA" },
      authHeaders(owner),
    );
    expect(badNonce.status).toBe(400);

    const badDate = await api(
      "PUT",
      "/v1/snapshots/2026-02-30",
      envelope(owner, "macos", undefined, "2026-02-30"),
      authHeaders(owner),
    );
    expect(badDate.status).toBe(400);

    const futureDay = "2099-01-01";
    const future = await api(
      "PUT",
      `/v1/snapshots/${futureDay}`,
      envelope(owner, "macos", undefined, futureDay),
      authHeaders(owner),
    );
    expect(future.status).toBe(400);

    env.SYNC_RATE_LIMITER = { limit: vi.fn(async () => ({ success: false })) };
    const pairingRateLimited = await api("POST", "/v1/pairing-tokens", undefined, authHeaders(owner));
    expect(pairingRateLimited.status).toBe(429);
    const rateLimited = await api("POST", "/v1/spaces", { deviceId: "mac-2", platform: "macos" });
    expect(rateLimited.status).toBe(429);
  });

  it("allows only the owner to delete the complete space", async () => {
    const owner = await createSpace();
    const peer = await pairDevice(owner, "android-1");
    await api("PUT", `/v1/snapshots/${day}`, envelope(peer, "android"), authHeaders(peer));

    const denied = await api("DELETE", "/v1/spaces/current", undefined, authHeaders(peer));
    expect(denied.status).toBe(403);

    const deleted = await api("DELETE", "/v1/spaces/current", undefined, authHeaders(owner));
    expect(deleted.status).toBe(200);
    for (const table of ["sync_spaces", "sync_devices", "sync_pairing_tokens", "encrypted_daily_snapshots"]) {
      const row = database.sqlite.prepare(`SELECT COUNT(*) AS count FROM ${table}`).get() as { count: number };
      expect(row.count).toBe(0);
    }

    const afterDelete = await api("GET", "/v1/devices", undefined, authHeaders(peer));
    expect(afterDelete.status).toBe(401);
  });

  it("cleans expired tokens and snapshots older than 400 days", async () => {
    const owner = await createSpace();
    await createPairing(owner);
    await api("PUT", `/v1/snapshots/${day}`, envelope(owner, "macos"), authHeaders(owner));
    database.sqlite.prepare("UPDATE encrypted_daily_snapshots SET local_day = '2000-01-01'").run();
    database.sqlite.prepare("UPDATE sync_pairing_tokens SET expires_at = 0").run();

    await cleanupExpiredData(env);

    expect(database.sqlite.prepare("SELECT COUNT(*) AS count FROM sync_pairing_tokens").get()).toEqual({ count: 0 });
    expect(database.sqlite.prepare("SELECT COUNT(*) AS count FROM encrypted_daily_snapshots").get()).toEqual({ count: 0 });
  });
});
