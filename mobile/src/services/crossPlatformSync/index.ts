import * as SecureStore from 'expo-secure-store';
import { requireNativeModule } from 'expo-modules-core';
import { Platform } from 'react-native';
import {
  buildAndroidDailySnapshot,
  parseDailySnapshot,
  type TimeMdDailyUsageSnapshot,
} from '../dailySnapshots';
import type { ScreenTimeProvider } from '../screenTime/types';
import {
  ENVELOPE_SCHEMA,
  authenticatedData,
  isBase64URLBytes,
  normalizeEndpoint,
  normalizePlatform,
  parsePairingCode,
  validOpaqueValue,
  validateEnvelope,
  type EncryptedDailySnapshotEnvelope,
} from './protocol';

export {
  ENVELOPE_SCHEMA,
  PAIRING_SCHEMA,
  authenticatedData,
  parsePairingCode,
  type EncryptedDailySnapshotEnvelope,
  type TimeMdPairingBundle,
} from './protocol';

const CONFIGURATION_KEY = 'timemd.crossPlatformSync.configuration.v1';

export type CrossPlatformSyncConfiguration = {
  apiURL: string;
  spaceId: string;
  deviceId: string;
  platform: 'android';
  credential: string;
  keyVersion: number;
  encryptionKey: string;
};

export type CrossPlatformDevice = {
  deviceId: string;
  platform: string;
  lastSeen?: string;
  revoked?: boolean;
};

export type CrossPlatformSyncResult = {
  localDeviceId: string;
  localDay: string;
  uploadedEntries: number;
  snapshots: TimeMdDailyUsageSnapshot[];
  rejectedSnapshots: number;
};

type NativeCryptoModule = {
  encryptCrossPlatformSnapshot?: (
    keyBase64Url: string,
    plaintext: string,
    aad: string,
  ) => Promise<{ nonce: string; ciphertext: string }>;
  decryptCrossPlatformSnapshot?: (
    keyBase64Url: string,
    nonceBase64Url: string,
    ciphertextBase64Url: string,
    aad: string,
  ) => Promise<string>;
};

let cachedNativeModule: NativeCryptoModule | null | undefined;

function nativeModule(): NativeCryptoModule | null {
  if (Platform.OS !== 'android') {
    return null;
  }
  if (cachedNativeModule !== undefined) {
    return cachedNativeModule;
  }
  try {
    cachedNativeModule = requireNativeModule<NativeCryptoModule>('ScrollCostScreenTime');
  } catch {
    cachedNativeModule = null;
  }
  return cachedNativeModule;
}

export function isCrossPlatformSyncAvailable(): boolean {
  const module = nativeModule();
  return Boolean(module?.encryptCrossPlatformSnapshot && module.decryptCrossPlatformSnapshot);
}

export async function loadCrossPlatformConfiguration(): Promise<CrossPlatformSyncConfiguration | null> {
  const raw = await SecureStore.getItemAsync(CONFIGURATION_KEY);
  if (!raw) {
    return null;
  }
  try {
    return validateConfiguration(JSON.parse(raw));
  } catch {
    await SecureStore.deleteItemAsync(CONFIGURATION_KEY).catch(() => undefined);
    return null;
  }
}

export async function pairAndroidWithMac(code: string): Promise<CrossPlatformSyncConfiguration> {
  if (Platform.OS !== 'android' || !isCrossPlatformSyncAvailable()) {
    throw new Error('Cross-platform sync requires an Android development or production build.');
  }
  const bundle = parsePairingCode(code);
  // Identity is scoped by space on the relay, so a stable non-secret ID lets a
  // reinstall rotate credentials instead of becoming a second remote device.
  const deviceId = 'android-companion-v1';
  const response = await jsonRequest<{ deviceId: string; credential: string }>(
    bundle.apiURL,
    '/v1/devices',
    {
      method: 'POST',
      body: JSON.stringify({
        spaceId: bundle.spaceId,
        pairingToken: bundle.pairingToken,
        deviceId,
        platform: 'android',
      }),
    },
  );
  if (response.deviceId !== deviceId || !validOpaqueValue(response.credential, 32, 512)) {
    throw new Error('The sync server returned invalid Android credentials.');
  }

  const configuration: CrossPlatformSyncConfiguration = {
    apiURL: normalizeEndpoint(bundle.apiURL),
    spaceId: bundle.spaceId,
    deviceId,
    platform: 'android',
    credential: response.credential,
    keyVersion: bundle.keyVersion,
    encryptionKey: bundle.encryptionKey,
  };
  await SecureStore.setItemAsync(CONFIGURATION_KEY, JSON.stringify(configuration), {
    keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
  });
  return configuration;
}

export async function disconnectCrossPlatformSync(): Promise<void> {
  const configuration = await requiredConfiguration();
  try {
    await authenticatedRequest<{ revoked: boolean }>(
      configuration,
      `/v1/devices/${encodeURIComponent(configuration.deviceId)}`,
      { method: 'DELETE' },
    );
  } catch (error) {
    // The Mac may already have revoked Android or deleted the whole space. In
    // that case there is no remote data left for this credential to clean up.
    if (!(error instanceof CrossPlatformSyncRequestError)
      || (error.status !== 401 && error.status !== 404)) {
      throw error;
    }
  }
  await SecureStore.deleteItemAsync(CONFIGURATION_KEY);
}

export async function listCrossPlatformDevices(
  configuration?: CrossPlatformSyncConfiguration,
): Promise<CrossPlatformDevice[]> {
  const config = configuration ?? await requiredConfiguration();
  const response = await authenticatedRequest<{ devices: CrossPlatformDevice[] }>(config, '/v1/devices', { method: 'GET' });
  return Array.isArray(response.devices) ? response.devices : [];
}

export async function syncAndroidToday(
  provider: ScreenTimeProvider,
  date: Date = new Date(),
): Promise<CrossPlatformSyncResult> {
  const configuration = await requiredConfiguration();
  const module = nativeModule();
  if (!module?.encryptCrossPlatformSnapshot || !module.decryptCrossPlatformSnapshot) {
    throw new Error('Android encryption is unavailable in this build.');
  }

  const snapshot = await buildAndroidDailySnapshot(provider, date, configuration.deviceId);
  const ownAAD = authenticatedData(
    configuration.spaceId,
    configuration.deviceId,
    configuration.platform,
    snapshot.localDay,
    configuration.keyVersion,
  );
  const sealed = await module.encryptCrossPlatformSnapshot(
    configuration.encryptionKey,
    JSON.stringify(snapshot),
    ownAAD,
  );
  const envelope: EncryptedDailySnapshotEnvelope = {
    schema: ENVELOPE_SCHEMA,
    version: 1,
    algorithm: 'A256GCM',
    keyVersion: configuration.keyVersion,
    localDay: snapshot.localDay,
    sourceDeviceId: configuration.deviceId,
    sourcePlatform: configuration.platform,
    nonce: sealed.nonce,
    ciphertext: sealed.ciphertext,
  };
  validateEnvelope(envelope);

  await authenticatedRequest<{ stored: boolean }>(
    configuration,
    `/v1/snapshots/${encodeURIComponent(snapshot.localDay)}`,
    { method: 'PUT', body: JSON.stringify(envelope) },
  );
  const response = await authenticatedRequest<{ snapshots: EncryptedDailySnapshotEnvelope[] }>(
    configuration,
    `/v1/snapshots/${encodeURIComponent(snapshot.localDay)}`,
    { method: 'GET' },
  );

  const snapshots: TimeMdDailyUsageSnapshot[] = [];
  let rejectedSnapshots = 0;
  for (const remoteEnvelope of response.snapshots ?? []) {
    try {
      validateEnvelope(remoteEnvelope);
      const aad = authenticatedData(
        configuration.spaceId,
        remoteEnvelope.sourceDeviceId,
        remoteEnvelope.sourcePlatform,
        remoteEnvelope.localDay,
        remoteEnvelope.keyVersion,
      );
      const plaintext = await module.decryptCrossPlatformSnapshot(
        configuration.encryptionKey,
        remoteEnvelope.nonce,
        remoteEnvelope.ciphertext,
        aad,
      );
      const remoteSnapshot = parseDailySnapshot(JSON.parse(plaintext));
      if (remoteSnapshot.sourceDeviceId !== remoteEnvelope.sourceDeviceId
        || normalizePlatform(remoteSnapshot.sourcePlatform) !== normalizePlatform(remoteEnvelope.sourcePlatform)
        || remoteSnapshot.localDay !== remoteEnvelope.localDay) {
        throw new Error('Snapshot identity mismatch.');
      }
      if (remoteSnapshot.sourceDeviceId !== configuration.deviceId) {
        snapshots.push(remoteSnapshot);
      }
    } catch {
      rejectedSnapshots += 1;
    }
  }

  return {
    localDeviceId: configuration.deviceId,
    localDay: snapshot.localDay,
    uploadedEntries: snapshot.entries.length,
    snapshots,
    rejectedSnapshots,
  };
}

async function requiredConfiguration(): Promise<CrossPlatformSyncConfiguration> {
  const configuration = await loadCrossPlatformConfiguration();
  if (!configuration) {
    throw new Error('Pair this Android device with the Mac app first.');
  }
  return configuration;
}

function validateConfiguration(value: unknown): CrossPlatformSyncConfiguration {
  if (!isRecord(value)
    || typeof value.apiURL !== 'string'
    || typeof value.spaceId !== 'string'
    || typeof value.deviceId !== 'string'
    || value.platform !== 'android'
    || typeof value.credential !== 'string'
    || typeof value.keyVersion !== 'number'
    || typeof value.encryptionKey !== 'string'
    || !validOpaqueValue(value.spaceId, 8, 256)
    || !validOpaqueValue(value.deviceId, 8, 256)
    || !validOpaqueValue(value.credential, 32, 512)
    || !isBase64URLBytes(value.encryptionKey, 32)) {
    throw new Error('Saved cross-platform sync credentials are invalid.');
  }
  return {
    apiURL: normalizeEndpoint(value.apiURL),
    spaceId: value.spaceId,
    deviceId: value.deviceId,
    platform: 'android',
    credential: value.credential,
    keyVersion: value.keyVersion,
    encryptionKey: value.encryptionKey,
  };
}

async function authenticatedRequest<T>(
  configuration: CrossPlatformSyncConfiguration,
  path: string,
  init: RequestInit,
): Promise<T> {
  return jsonRequest<T>(configuration.apiURL, path, {
    ...init,
    headers: {
      ...init.headers,
      Authorization: `Bearer ${configuration.credential}`,
      'X-TimeMD-Space-ID': configuration.spaceId,
      'X-TimeMD-Device-ID': configuration.deviceId,
    },
  });
}

class CrossPlatformSyncRequestError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
    this.name = 'CrossPlatformSyncRequestError';
  }
}

async function jsonRequest<T>(apiURL: string, path: string, init: RequestInit): Promise<T> {
  const response = await fetch(`${normalizeEndpoint(apiURL)}${path}`, {
    ...init,
    headers: {
      Accept: 'application/json',
      'Cache-Control': 'no-store',
      'Content-Type': 'application/json',
      ...init.headers,
    },
  });
  const body = await response.json().catch(() => null) as unknown;
  if (!response.ok) {
    const nestedError = isRecord(body) && isRecord(body.error) ? body.error : null;
    const message = isRecord(body) && typeof body.message === 'string'
      ? body.message
      : nestedError && typeof nestedError.message === 'string'
        ? nestedError.message
        : isRecord(body) && typeof body.error === 'string'
          ? body.error
          : `Sync server request failed (HTTP ${response.status}).`;
    throw new CrossPlatformSyncRequestError(response.status, message);
  }
  return body as T;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
