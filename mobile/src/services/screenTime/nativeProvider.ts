import { Platform } from 'react-native';
import { requireNativeModule } from 'expo-modules-core';
import type { TrackedTarget } from '../../types';
import { isBundleIdentifierLabel, resolveIOSAppNames } from './appNameResolver';
import type { ScreenTimeAuthorization, ScreenTimeDetailedUsage, ScreenTimeProvider, ScreenTimeUsage } from './types';

type NativeTargetGroup = {
  id: string;
  name: string;
  type: 'app' | 'website';
  enabled: boolean;
  historyMinutes: number;
  remoteMinutes: number;
  androidPackageNames: string[];
  iosBundleIdentifiers: string[];
  macosBundleIdentifiers: string[];
  domains: string[];
};

type NativeScreenTimeModule = {
  getAuthorizationStatus: () => Promise<ScreenTimeAuthorization>;
  requestAuthorization: () => Promise<ScreenTimeAuthorization>;
  openSettings: () => Promise<void>;
  getDailyUsage: (startMs: number, endMs: number) => Promise<ScreenTimeUsage[]>;
  getDetailedUsage?: (startMs: number, endMs: number) => Promise<ScreenTimeDetailedUsage[]>;
  scheduleDailyDigest: (
    hour: number,
    minute: number,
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
    remoteMinutes: target.remoteMinutes ?? 0,
    androidPackageNames: target.androidPackageNames ?? [],
    iosBundleIdentifiers: target.iosBundleIdentifiers ?? [],
    macosBundleIdentifiers: target.macosBundleIdentifiers ?? [],
    domains: target.domains ?? [],
  }));
}

export async function readNativeScreenTimeForIntegration(date: Date): Promise<{
  usage: ScreenTimeUsage[];
  detailedUsage: ScreenTimeDetailedUsage[];
  startMs: number;
  endMs: number;
}> {
  const nativeModule = getNativeModule();
  if (!nativeModule) {
    throw new Error('The native Screen Time module is unavailable.');
  }

  const { startMs, endMs } = dayRange(date);
  const [usage, detailedUsage] = await Promise.all([
    nativeModule.getDailyUsage(startMs, endMs),
    nativeModule.getDetailedUsage?.(startMs, endMs) ?? Promise.resolve([]),
  ]);

  // Deliberately bypass resolveIOSAppNames: diagnostics must not send or cache
  // observed identifiers while proving that the native bridge works.
  return { usage, detailedUsage, startMs, endMs };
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

    async scheduleDailyDigest({ hour, minute, targets }): Promise<boolean> {
      return nativeModule.scheduleDailyDigest(hour, minute, toNativeTargets(targets));
    },

    async cancelDailyDigest(): Promise<void> {
      return nativeModule.cancelDailyDigest();
    },

    async getDailyUsage(date: Date): Promise<ScreenTimeUsage[]> {
      const { startMs, endMs } = dayRange(date);
      const usage = await nativeModule.getDailyUsage(startMs, endMs);
      const resolvedAppNames = Platform.OS === 'ios'
        ? await resolveIOSAppNames(usage
          .filter((item) => item.type === 'app' && isBundleIdentifierLabel(item.displayName, item.identifier))
          .map((item) => item.identifier))
        : new Map<string, string>();

      return usage.map((item) => {
        const rawMilliseconds = Math.max(0, item.rawMilliseconds ?? item.minutes * 60_000);
        const resolvedName = resolvedAppNames.get(item.identifier.trim().toLowerCase());
        return {
          targetId: item.targetId,
          type: item.type,
          identifier: item.identifier,
          name: resolvedName ?? item.name,
          displayName: resolvedName ?? item.displayName,
          category: item.category,
          minutes: rawMilliseconds / 60_000,
          source: item.source,
          rawMilliseconds,
          sourceMinutes: item.sourceMinutes,
        };
      });
    },

    async getDetailedUsage(date: Date): Promise<ScreenTimeDetailedUsage[]> {
      if (!nativeModule.getDetailedUsage) {
        return [];
      }

      const { startMs, endMs } = dayRange(date);
      const usage = await nativeModule.getDetailedUsage(startMs, endMs);

      return usage.map((item) => ({
        kind: item.kind,
        identifier: item.identifier,
        displayName: item.displayName,
        category: item.category,
        deviceName: item.deviceName,
        deviceModel: item.deviceModel,
        startMs: item.startMs,
        endMs: item.endMs,
        durationMs: Math.max(0, item.durationMs),
        minutes: Math.max(0, Math.round(item.minutes)),
        pickups: item.pickups,
        notifications: item.notifications,
      }));
    },
  };
}
