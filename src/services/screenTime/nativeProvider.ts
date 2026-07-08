import { Platform } from 'react-native';
import { requireNativeModule } from 'expo-modules-core';
import type { TrackedTarget } from '../../types';
import type { ScreenTimeAuthorization, ScreenTimeProvider, ScreenTimeUsage } from './types';

type NativeTargetGroup = {
  id: string;
  name: string;
  type: 'app' | 'website';
  enabled: boolean;
  historyMinutes: number;
  androidPackageNames: string[];
  iosBundleIdentifiers: string[];
  domains: string[];
};

type NativeScreenTimeModule = {
  getAuthorizationStatus: () => Promise<ScreenTimeAuthorization>;
  requestAuthorization: () => Promise<ScreenTimeAuthorization>;
  openSettings: () => Promise<void>;
  getDailyUsage: (startMs: number, endMs: number, targets: NativeTargetGroup[]) => Promise<ScreenTimeUsage[]>;
  scheduleDailyDigest: (
    hour: number,
    minute: number,
    hourlyValue: number,
    currencySymbol: string,
    targets: NativeTargetGroup[],
  ) => Promise<boolean>;
  cancelDailyDigest: () => Promise<void>;
};

let cachedNativeModule: NativeScreenTimeModule | null | undefined;

function getNativeModule(): NativeScreenTimeModule | null {
  if (Platform.OS === 'web') {
    return null;
  }

  if (cachedNativeModule !== undefined) {
    return cachedNativeModule;
  }

  try {
    cachedNativeModule = requireNativeModule<NativeScreenTimeModule>('ScrollCostScreenTime');
  } catch (error) {
    cachedNativeModule = null;
  }

  return cachedNativeModule;
}

function dayRange(date: Date): { startMs: number; endMs: number } {
  const start = new Date(date);
  start.setHours(0, 0, 0, 0);

  const end = new Date(start);
  end.setDate(start.getDate() + 1);

  return { startMs: start.getTime(), endMs: end.getTime() };
}

function toNativeTargets(targets: TrackedTarget[]): NativeTargetGroup[] {
  return targets.map((target) => ({
    id: target.id,
    name: target.name,
    type: target.type,
    enabled: target.enabled,
    historyMinutes: target.historyMinutes ?? 0,
    androidPackageNames: target.androidPackageNames ?? [],
    iosBundleIdentifiers: target.iosBundleIdentifiers ?? [],
    domains: target.domains ?? [],
  }));
}

export function createNativeScreenTimeProvider(): ScreenTimeProvider | null {
  const nativeModule = getNativeModule();
  if (!nativeModule) {
    return null;
  }

  return {
    kind: 'native',

    async getAuthorizationStatus(): Promise<ScreenTimeAuthorization> {
      return nativeModule.getAuthorizationStatus();
    },

    async requestAuthorization(): Promise<ScreenTimeAuthorization> {
      return nativeModule.requestAuthorization();
    },

    async openSettings(): Promise<void> {
      return nativeModule.openSettings();
    },

    async scheduleDailyDigest({ hour, minute, hourlyValue, currencySymbol, targets }): Promise<boolean> {
      return nativeModule.scheduleDailyDigest(hour, minute, hourlyValue, currencySymbol, toNativeTargets(targets));
    },

    async cancelDailyDigest(): Promise<void> {
      return nativeModule.cancelDailyDigest();
    },

    async getDailyUsage(date: Date, targets: TrackedTarget[]): Promise<ScreenTimeUsage[]> {
      const { startMs, endMs } = dayRange(date);
      const usage = await nativeModule.getDailyUsage(startMs, endMs, toNativeTargets(targets));

      return usage.map((item) => ({
        targetId: item.targetId,
        minutes: Math.max(0, Math.round(item.minutes)),
        source: item.source,
        rawMilliseconds: item.rawMilliseconds,
      }));
    },
  };
}
