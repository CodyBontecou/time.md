export const PAIRING_SCHEMA = 'tech.isolated.timemd.pairing.v1';
export const ENVELOPE_SCHEMA = 'tech.isolated.timemd.encrypted-daily-snapshot.v1';

export type TimeMdPairingBundle = {
  schema: typeof PAIRING_SCHEMA;
  version: 1;
  apiURL: string;
  spaceId: string;
  pairingToken: string;
  keyVersion: number;
  encryptionKey: string;
};

export type EncryptedDailySnapshotEnvelope = {
  schema: typeof ENVELOPE_SCHEMA;
  version: 1;
  algorithm: 'A256GCM';
  keyVersion: number;
  localDay: string;
  sourceDeviceId: string;
  sourcePlatform: string;
  nonce: string;
  ciphertext: string;
};

export function parsePairingCode(code: string): TimeMdPairingBundle {
  const trimmed = code.trim();
  let url: URL;
  try {
    url = new URL(trimmed);
  } catch {
    throw new Error('This is not a valid time.md pairing code.');
  }
  if (url.protocol !== 'timemd:' || url.hostname !== 'sync-pair') {
    throw new Error('This pairing code is for a different action.');
  }
  const encoded = url.searchParams.get('data');
  if (!encoded) {
    throw new Error('The pairing code is incomplete.');
  }

  let value: unknown;
  try {
    value = JSON.parse(decodeBase64URLString(encoded));
  } catch {
    throw new Error('The pairing code could not be decoded.');
  }
  if (!isRecord(value)
    || value.schema !== PAIRING_SCHEMA
    || value.version !== 1
    || typeof value.apiURL !== 'string'
    || typeof value.spaceId !== 'string'
    || typeof value.pairingToken !== 'string'
    || typeof value.keyVersion !== 'number'
    || typeof value.encryptionKey !== 'string'
    || !validOpaqueValue(value.spaceId, 8, 256)
    || !validOpaqueValue(value.pairingToken, 32, 512)
    || value.keyVersion < 1
    || !isBase64URLBytes(value.encryptionKey, 32)) {
    throw new Error('The pairing code is invalid.');
  }
  return {
    schema: PAIRING_SCHEMA,
    version: 1,
    apiURL: normalizeEndpoint(value.apiURL),
    spaceId: value.spaceId,
    pairingToken: value.pairingToken,
    keyVersion: value.keyVersion,
    encryptionKey: value.encryptionKey,
  };
}

export function authenticatedData(
  spaceId: string,
  sourceDeviceId: string,
  sourcePlatform: string,
  localDay: string,
  keyVersion: number,
): string {
  return [
    ENVELOPE_SCHEMA,
    '1',
    spaceId,
    sourceDeviceId,
    sourcePlatform,
    localDay,
    `${keyVersion}`,
    'A256GCM',
  ].join('\n');
}

export function validateEnvelope(value: unknown): asserts value is EncryptedDailySnapshotEnvelope {
  if (!isRecord(value)
    || value.schema !== ENVELOPE_SCHEMA
    || value.version !== 1
    || value.algorithm !== 'A256GCM'
    || typeof value.keyVersion !== 'number'
    || value.keyVersion < 1
    || typeof value.localDay !== 'string'
    || !/^\d{4}-\d{2}-\d{2}$/.test(value.localDay)
    || typeof value.sourceDeviceId !== 'string'
    || !validOpaqueValue(value.sourceDeviceId, 8, 256)
    || typeof value.sourcePlatform !== 'string'
    || !/^(macos|android)$/i.test(value.sourcePlatform)
    || typeof value.nonce !== 'string'
    || !isBase64URLBytes(value.nonce, 12)
    || typeof value.ciphertext !== 'string'
    || !/^[A-Za-z0-9_-]+$/.test(value.ciphertext)
    || value.ciphertext.length > 700_000) {
    throw new Error('The encrypted sync envelope is invalid.');
  }
}

export function normalizeEndpoint(value: string): string {
  let url: URL;
  try {
    url = new URL(value.trim().replace(/\/+$/, ''));
  } catch {
    throw new Error('The pairing code contains an invalid sync server URL.');
  }
  const isHTTPS = url.protocol === 'https:';
  const developmentMode = typeof __DEV__ !== 'undefined' && __DEV__;
  const isDevelopmentHTTP = developmentMode
    && url.protocol === 'http:'
    && (url.hostname === 'localhost'
      || url.hostname === '127.0.0.1'
      || /^10\./.test(url.hostname)
      || /^192\.168\./.test(url.hostname)
      || /^172\.(1[6-9]|2\d|3[01])\./.test(url.hostname));
  if ((!isHTTPS && !isDevelopmentHTTP)
    || url.username
    || url.password
    || url.search
    || url.hash
    || (url.pathname !== '/' && url.pathname !== '')) {
    throw new Error('Cross-platform sync requires a trusted HTTPS endpoint.');
  }
  return `${url.protocol}//${url.host}`;
}

export function isBase64URLBytes(value: string, expectedBytes: number): boolean {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) {
    return false;
  }
  return Math.floor(value.length * 6 / 8) === expectedBytes;
}

export function validOpaqueValue(value: string, minimum: number, maximum: number): boolean {
  return value.length >= minimum && value.length <= maximum && /^[A-Za-z0-9._~-]+$/.test(value);
}

export function normalizePlatform(value: string): string {
  const normalized = value.toLowerCase();
  if (normalized.includes('android')) return 'android';
  if (normalized.includes('ios') || normalized.includes('iphone') || normalized.includes('ipad')) return 'ios';
  if (normalized.includes('mac')) return 'macos';
  return normalized;
}

function decodeBase64URLString(value: string): string {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const normalized = value.replace(/-/g, '+').replace(/_/g, '/');
  let bits = 0;
  let bitCount = 0;
  const bytes: number[] = [];
  for (const character of normalized) {
    const index = alphabet.indexOf(character);
    if (index < 0) {
      throw new Error('Invalid base64url data.');
    }
    bits = (bits << 6) | index;
    bitCount += 6;
    if (bitCount >= 8) {
      bitCount -= 8;
      bytes.push((bits >> bitCount) & 0xff);
      bits &= (1 << bitCount) - 1;
    }
  }
  const escaped = bytes.map((byte) => `%${byte.toString(16).padStart(2, '0')}`).join('');
  return decodeURIComponent(escaped);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
