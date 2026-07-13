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

type NativeICloudSyncModule = {
  getICloudAccountStatus?: () => Promise<ICloudAccountStatus>;
  pushCloudKitDailySnapshot?: (
    localDay: string,
    sourceDeviceId: string,
    sourcePlatform: string,
    payloadJson: string,
  ) => Promise<{ ok: boolean; recordName?: string; localDay?: string; modifiedAtMs?: number; error?: string }>;
  fetchCloudKitDailySnapshots?: (localDay: string) => Promise<ICloudSnapshotEnvelope[]>;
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
