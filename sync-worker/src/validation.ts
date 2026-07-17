import { HttpError } from "./http";
import type { SnapshotEnvelope } from "./types";

export const MAX_CIPHERTEXT_BYTES = 512 * 1024;
export const MAX_SPACE_CIPHERTEXT_BYTES = 50 * 1024 * 1024;
export const MAX_REQUEST_BODY_BYTES = 768 * 1024;
export const SNAPSHOT_RETENTION_DAYS = 400;
export const SNAPSHOT_SCHEMA = "tech.isolated.timemd.encrypted-daily-snapshot.v1";

const DEVICE_ID_PATTERN = /^[A-Za-z0-9._:-]+$/;
const SUPPORTED_PLATFORMS = new Set(["macos", "android"]);
const DAY_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;
const BASE64URL_PATTERN = /^[A-Za-z0-9_-]+$/;
const SNAPSHOT_KEYS = new Set([
  "schema",
  "version",
  "algorithm",
  "keyVersion",
  "localDay",
  "sourceDeviceId",
  "sourcePlatform",
  "nonce",
  "ciphertext",
]);

export async function readJsonObject(request: Request): Promise<Record<string, unknown>> {
  const contentLength = request.headers.get("Content-Length");
  if (contentLength !== null && Number(contentLength) > MAX_REQUEST_BODY_BYTES) {
    throw new HttpError(413, "payload_too_large", "Request body is too large");
  }

  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > MAX_REQUEST_BODY_BYTES) {
    throw new HttpError(413, "payload_too_large", "Request body is too large");
  }

  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    throw new HttpError(400, "invalid_json", "Request body must be valid JSON");
  }
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new HttpError(400, "invalid_body", "Request body must be a JSON object");
  }
  return value as Record<string, unknown>;
}

export function requireDeviceId(value: unknown): string {
  if (
    typeof value !== "string" ||
    value.length < 1 ||
    value.length > 128 ||
    !DEVICE_ID_PATTERN.test(value)
  ) {
    throw new HttpError(400, "invalid_device_id", "deviceId is invalid");
  }
  return value;
}

export function requirePlatform(value: unknown): string {
  if (
    typeof value !== "string" ||
    value.length < 1 ||
    value.length > 32 ||
    !SUPPORTED_PLATFORMS.has(value)
  ) {
    throw new HttpError(400, "invalid_platform", "platform is invalid");
  }
  return value;
}

export function requireSpaceId(value: unknown): string {
  if (typeof value !== "string" || !/^[0-9a-f-]{36}$/.test(value)) {
    throw new HttpError(400, "invalid_space_id", "spaceId is invalid");
  }
  return value;
}

export function requirePairingToken(value: unknown): string {
  if (typeof value !== "string" || value.length !== 43 || !BASE64URL_PATTERN.test(value)) {
    throw new HttpError(400, "invalid_pairing_token", "pairingToken is invalid");
  }
  return value;
}

export function requireLocalDay(value: unknown): string {
  if (typeof value !== "string") {
    throw new HttpError(400, "invalid_local_day", "localDay must use YYYY-MM-DD");
  }
  const match = DAY_PATTERN.exec(value);
  if (!match) throw new HttpError(400, "invalid_local_day", "localDay must use YYYY-MM-DD");

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(Date.UTC(year, month - 1, day));
  if (
    date.getUTCFullYear() !== year ||
    date.getUTCMonth() !== month - 1 ||
    date.getUTCDate() !== day
  ) {
    throw new HttpError(400, "invalid_local_day", "localDay is not a calendar date");
  }
  return value;
}

export function requireRetainedLocalDay(value: unknown, now = new Date()): string {
  const localDay = requireLocalDay(value);
  const dayStart = Date.parse(`${localDay}T00:00:00.000Z`);
  const currentUTCStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const earliest = currentUTCStart - SNAPSHOT_RETENTION_DAYS * 86_400_000;
  const latest = currentUTCStart + 86_400_000;
  if (dayStart < earliest || dayStart > latest) {
    throw new HttpError(
      400,
      "local_day_out_of_range",
      `localDay must be within the ${SNAPSHOT_RETENTION_DAYS}-day retention window`,
    );
  }
  return localDay;
}

function decodedBase64UrlLength(value: unknown, field: string): number {
  if (typeof value !== "string" || !BASE64URL_PATTERN.test(value) || value.length % 4 === 1) {
    throw new HttpError(400, `invalid_${field}`, `${field} must be unpadded base64url`);
  }
  return Math.floor(value.length * 3 / 4);
}

export function requireSnapshotEnvelope(value: Record<string, unknown>): SnapshotEnvelope {
  if (Object.keys(value).some((key) => !SNAPSHOT_KEYS.has(key)) || Object.keys(value).length !== SNAPSHOT_KEYS.size) {
    throw new HttpError(400, "invalid_envelope", "Envelope fields are invalid");
  }
  if (value.schema !== SNAPSHOT_SCHEMA || value.version !== 1 || value.algorithm !== "A256GCM") {
    throw new HttpError(400, "invalid_envelope", "Envelope schema, version, or algorithm is invalid");
  }
  if (!Number.isInteger(value.keyVersion) || (value.keyVersion as number) < 1 || (value.keyVersion as number) > 2_147_483_647) {
    throw new HttpError(400, "invalid_key_version", "keyVersion is invalid");
  }

  const localDay = requireLocalDay(value.localDay);
  const sourceDeviceId = requireDeviceId(value.sourceDeviceId);
  const sourcePlatform = requirePlatform(value.sourcePlatform);
  if (decodedBase64UrlLength(value.nonce, "nonce") !== 12) {
    throw new HttpError(400, "invalid_nonce", "nonce must encode exactly 12 bytes");
  }
  const ciphertextBytes = decodedBase64UrlLength(value.ciphertext, "ciphertext");
  if (ciphertextBytes < 16) {
    throw new HttpError(400, "invalid_ciphertext", "ciphertext is too short");
  }
  if (ciphertextBytes > MAX_CIPHERTEXT_BYTES) {
    throw new HttpError(413, "payload_too_large", "ciphertext is too large");
  }

  return {
    schema: SNAPSHOT_SCHEMA,
    version: 1,
    algorithm: "A256GCM",
    keyVersion: value.keyVersion as number,
    localDay,
    sourceDeviceId,
    sourcePlatform,
    nonce: value.nonce as string,
    ciphertext: value.ciphertext as string,
  };
}
