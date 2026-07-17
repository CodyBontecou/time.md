import AsyncStorage from '@react-native-async-storage/async-storage';
import { requireNativeModule } from 'expo-modules-core';
import * as SecureStore from 'expo-secure-store';
import { Platform } from 'react-native';

const DEVICE_ID_KEY = 'timemd.mobile.icloud.deviceId.v1';

export type ICloudAccountStatus = 'available' | 'couldNotDetermine' | 'noAccount' | 'restricted' | 'temporarilyUnavailable' | 'unknown' | 'unavailable';

export type ICloudSnapshotEnvelope = {
  recordName: string;
  modifiedAtMs: number;
  payloadJson: string;
};

export type ICloudIntegrationProbe = {
  accountAvailable: boolean;
  encryptedRoundTrip: boolean;
  queryWorked: boolean;
  upsertWorked: boolean;
  cleanupWorked: boolean;
  errorCode?: string;
};

type NativeICloudSyncModule = {
  getICloudAccountStatus?: () => Promise<ICloudAccountStatus>;
  pushCloudKitDailySnapshot?: (
    localDay: string,
    sourceDeviceId: string,
    sourcePlatform: string,
    payloadJson: string,
  ) => Promise<{ ok: boolean; recordName?: string; localDay?: string; modifiedAtMs?: number; error?: string }>;
  fetchCloudKitDailySnapshots?: (localDay: string) => Promise<ICloudSnapshotEnvelope[]>;
  runCloudKitIntegrationTest?: (runId: string) => Promise<ICloudIntegrationProbe>;
};

let cachedNativeModule: NativeICloudSyncModule | null | undefined;

function nativeModule(): NativeICloudSyncModule | null {
  if (Platform.OS !== 'ios') {
    return null;
  }

  if (cachedNativeModule !== undefined) {
    return cachedNativeModule;
  }

  try {
    cachedNativeModule = requireNativeModule<NativeICloudSyncModule>('ScrollCostScreenTime');
  } catch {
    cachedNativeModule = null;
  }

  return cachedNativeModule;
}

export function isICloudSyncAvailable(): boolean {
  const module = nativeModule();
  return Boolean(module?.getICloudAccountStatus && module.pushCloudKitDailySnapshot && module.fetchCloudKitDailySnapshots);
}

export async function getICloudDeviceId(): Promise<string> {
  const durable = await SecureStore.getItemAsync(DEVICE_ID_KEY);
  if (durable) {
    return durable;
  }

  const legacy = await AsyncStorage.getItem(DEVICE_ID_KEY);
  const deviceId = legacy || `ios-${randomId()}`;
  await SecureStore.setItemAsync(DEVICE_ID_KEY, deviceId, {
    keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
  });
  if (!legacy) {
    await AsyncStorage.setItem(DEVICE_ID_KEY, deviceId);
  }
  return deviceId;
}

export async function getICloudAccountStatus(): Promise<ICloudAccountStatus> {
  const module = nativeModule();
  if (!module?.getICloudAccountStatus) {
    return 'unavailable';
  }
  return module.getICloudAccountStatus();
}

export async function pushICloudDailySnapshot(localDay: string, payload: unknown): Promise<{ recordName?: string; modifiedAtMs?: number }> {
  const module = nativeModule();
  if (!module?.pushCloudKitDailySnapshot) {
    throw new Error('iCloud sync is only available in the iOS development or production build.');
  }

  const sourceDeviceId = await getICloudDeviceId();
  const response = await module.pushCloudKitDailySnapshot(
    localDay,
    sourceDeviceId,
    Platform.OS,
    JSON.stringify(payload),
  );

  if (!response.ok) {
    throw new Error(response.error ?? 'iCloud sync failed.');
  }

  return { recordName: response.recordName, modifiedAtMs: response.modifiedAtMs };
}

export async function fetchICloudDailySnapshots(localDay: string): Promise<ICloudSnapshotEnvelope[]> {
  const module = nativeModule();
  if (!module?.fetchCloudKitDailySnapshots) {
    throw new Error('iCloud sync is only available in the iOS development or production build.');
  }

  return module.fetchCloudKitDailySnapshots(localDay);
}

/**
 * Runs a synthetic, self-cleaning CloudKit round trip. The native function is
 * operational only in Debug builds and returns booleans/error codes, never records.
 */
export async function runICloudIntegrationTest(runId: string): Promise<ICloudIntegrationProbe> {
  if (!__DEV__) {
    throw new Error('The CloudKit integration probe is disabled in Release builds.');
  }

  const module = nativeModule();
  if (!module?.runCloudKitIntegrationTest) {
    throw new Error('The CloudKit integration probe is only available in an iOS Debug build.');
  }

  return module.runCloudKitIntegrationTest(runId);
}

function randomId(): string {
  const globalCrypto = globalThis.crypto as { randomUUID?: () => string } | undefined;
  if (globalCrypto?.randomUUID) {
    return globalCrypto.randomUUID().toLowerCase();
  }

  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (char) => {
    const random = Math.floor(Math.random() * 16);
    const value = char === 'x' ? random : (random & 0x3) | 0x8;
    return value.toString(16);
  });
}
