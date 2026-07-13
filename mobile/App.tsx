import AsyncStorage from '@react-native-async-storage/async-storage';
import * as FileSystem from 'expo-file-system';
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  AppState,
  Image,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  SafeAreaView,
  ScrollView,
  Share,
  StatusBar,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { BottomTabBar, type AppTab } from './src/components/BottomTabBar';
import { Button } from './src/components/Button';
import { Card } from './src/components/Card';
import { DashboardFilters } from './src/components/DashboardFilters';
import { SectionHeader } from './src/components/SectionHeader';
import { Toggle } from './src/components/Toggle';
import { UsageVisualizations } from './src/components/UsageVisualizations';
import {
  calculateCost,
  currencySymbols,
  dailyProjection,
  formatCurrency,
  formatDuration,
  sumMinutes,
} from './src/domain/cost';
import {
  aggregateFilteredUsage,
  allUsageSources,
  createDailyUsageSnapshot,
  emptySourceMinutes,
  sanitizeUsageArchive,
  sourceMinutesForTarget,
  sumSourceMinutes,
  withUsageSnapshot,
  type UsageArchive,
} from './src/domain/usageFilters';
import {
  importBrowserHistoryFile,
  type BrowserHistoryImportSummary,
  type BrowserHistoryTargetEstimate,
} from './src/services/browserHistory';
import { ensureNotificationPermissions, scheduleDailyDigest, sendTestDigest } from './src/services/notifications';
import {
  friendlyAppNameFromBundleIdentifier,
  isBundleIdentifierLabel,
  resolveIOSAppNames,
} from './src/services/screenTime/appNameResolver';
import {
  getScreenTimeProvider,
  type ScreenTimeAuthorization,
  type ScreenTimeDetailedUsage,
  type ScreenTimeUsage,
} from './src/services/screenTime';
import {
  createSyncToken,
  fetchRemoteDailyUsage,
  hasSyncConfig,
  localDateKey,
  remoteMinutes,
  type RemoteDailyUsageResponse,
  type RemoteDailyUsageTotal,
} from './src/services/sync';
import {
  fetchICloudDailySnapshots,
  getICloudAccountStatus,
  getICloudDeviceId,
  isICloudSyncAvailable,
  pushICloudDailySnapshot,
  type ICloudAccountStatus,
  type ICloudSnapshotEnvelope,
} from './src/services/iCloudSync';
import { colors, radius, spacing, typography } from './src/theme/geist';
import type {
  CurrencyCode,
  TrackedTarget,
  UsageRange,
  UsageSource,
  UsageSourceMinutes,
} from './src/types';

const SETTINGS_KEY = 'timemd.mobile.settings.v2';
const LEGACY_SETTINGS_KEYS = ['timemd.mobile.settings.v1', 'scrollcost.settings.v1'] as const;
const AUTO_DEVICE_REFRESH_MS = 5 * 60 * 1000;
const AUTO_DEVICE_ACTIVE_THROTTLE_MS = 30 * 1000;
const AUTO_CLOUD_SYNC_MS = 2 * 60 * 1000;
const AUTO_CLOUD_ACTIVE_THROTTLE_MS = 30 * 1000;
const AUTO_ICLOUD_SYNC_MS = 5 * 60 * 1000;
const AUTO_ICLOUD_ACTIVE_THROTTLE_MS = 45 * 1000;
const currencies: CurrencyCode[] = ['INR', 'USD', 'EUR', 'GBP'];

type PersistedTarget = Pick<TrackedTarget, 'id' | 'enabled' | 'minutes'> & Partial<TrackedTarget>;

type PersistedSettings = {
  hourlyValue: string;
  currency: CurrencyCode;
  dailyLimitHours: string;
  digestTime: string;
  syncApiUrl?: string;
  syncToken?: string;
  iCloudSyncEnabled?: boolean;
  localDay?: string;
  dailyTotals?: Record<string, number>;
  usageArchive?: UsageArchive;
  usageRange?: UsageRange;
  usageSources?: UsageSource[];
  targets: PersistedTarget[];
};

type ScreenTimeExportSummary = {
  fileName: string;
  detailedRows: number;
  targetCount: number;
  exportedAtLabel: string;
};

type ICloudSyncSummary = {
  pushedRecordName?: string;
  pulledSnapshots: number;
  pulledMinutes: number;
  localDay: string;
  status: ICloudAccountStatus | 'notChecked';
};

type TimeMdCloudSyncUsageEntry = {
  id: string;
  sourceDeviceId: string;
  sourcePlatform: string;
  streamType: string;
  appName: string;
  startTime: string;
  durationSeconds: number;
  url?: string;
  title?: string;
  metadataHash?: string;
};

type TimeMdCloudSyncDailySnapshot = {
  schema: 'tech.isolated.timemd.cloudkit.daily-usage.v1';
  schemaVersion: 1;
  app: string;
  generatedAt: string;
  localDay: string;
  sourceDeviceId: string;
  sourcePlatform: string;
  sourceAppVersion?: string;
  entries: TimeMdCloudSyncUsageEntry[];
};

function parsePositiveNumber(value: string, fallback: number): number {
  const parsed = Number(value.replace(/,/g, '').trim());
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback;
}

function parseDigestTime(value: string): { hour: number; minute: number; label: string } {
  const match = /^(\d{1,2}):(\d{2})$/.exec(value.trim());
  const rawHour = match ? Number(match[1]) : 21;
  const rawMinute = match ? Number(match[2]) : 30;
  const hour = Math.min(23, Math.max(0, rawHour));
  const minute = Math.min(59, Math.max(0, rawMinute));

  return {
    hour,
    minute,
    label: `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`,
  };
}

function exportFileName(date: Date, generatedAt: Date): string {
  const timestamp = generatedAt.toISOString().replace(/[:.]/g, '-');
  return `timemd-mobile-screentime-${localDateKey(date)}-${timestamp}.json`;
}

function isCurrentLocalDay(date: Date): boolean {
  return localDateKey(date) === localDateKey(new Date());
}

function withDailyTotal(history: Record<string, number>, localDay: string, minutes: number): Record<string, number> {
  const next = { ...history, [localDay]: Math.max(0, Math.round(minutes)) };
  const retainedKeys = Object.keys(next).sort().slice(-370);
  return Object.fromEntries(retainedKeys.map((key) => [key, next[key]]));
}

function hourlyMinutesFromDetailedUsage(
  records: ScreenTimeDetailedUsage[],
  date: Date,
  targets: TrackedTarget[],
): number[] {
  const hourlyMinutes = Array.from({ length: 24 }, () => 0);
  const sourceRecords = records.filter((record) => {
    if (record.kind !== 'application' || record.deviceModel?.toLowerCase() === 'mac') {
      return false;
    }
    const matchedIds = matchedTargetIdsForDetailedUsage(record, targets);
    return matchedIds.length === 0 || matchedIds.some(
      (targetId) => targets.find((target) => target.id === targetId)?.enabled !== false,
    );
  });
  const dayStart = new Date(date);
  dayStart.setHours(0, 0, 0, 0);
  const dayStartMs = dayStart.getTime();
  const dayEndMs = dayStartMs + 24 * 60 * 60 * 1000;

  for (const record of sourceRecords) {
    if (typeof record.startMs !== 'number' || !Number.isFinite(record.startMs)) {
      continue;
    }

    const startMs = Math.max(dayStartMs, record.startMs);
    const fallbackEndMs = record.startMs + Math.max(0, record.durationMs);
    const rawEndMs = typeof record.endMs === 'number' && Number.isFinite(record.endMs) ? record.endMs : fallbackEndMs;
    const endMs = Math.min(dayEndMs, rawEndMs);
    if (endMs <= startMs) {
      continue;
    }

    const firstHour = Math.max(0, Math.floor((startMs - dayStartMs) / (60 * 60 * 1000)));
    const lastHour = Math.min(23, Math.floor((endMs - 1 - dayStartMs) / (60 * 60 * 1000)));
    for (let hour = firstHour; hour <= lastHour; hour += 1) {
      const hourStartMs = dayStartMs + hour * 60 * 60 * 1000;
      const hourEndMs = hourStartMs + 60 * 60 * 1000;
      const overlapMs = Math.max(0, Math.min(endMs, hourEndMs) - Math.max(startMs, hourStartMs));
      hourlyMinutes[hour] += overlapMs / 60_000;
    }
  }

  return hourlyMinutes.map((minutes) => Math.max(0, Math.round(minutes)));
}

function normalizeDomainName(value: string): string {
  return value
    .trim()
    .toLowerCase()
    .replace(/^https?:\/\//, '')
    .replace(/^www\./, '')
    .split(/[/?#]/)[0];
}

function domainMatches(recordDomain: string, targetDomain: string): boolean {
  const normalizedRecordDomain = normalizeDomainName(recordDomain);
  const normalizedTargetDomain = normalizeDomainName(targetDomain);
  return normalizedRecordDomain === normalizedTargetDomain || normalizedRecordDomain.endsWith(`.${normalizedTargetDomain}`);
}

function matchedTargetIdsForDetailedUsage(record: ScreenTimeDetailedUsage, targets: TrackedTarget[]): string[] {
  const identifier = record.identifier.toLowerCase();

  return targets
    .filter((target) => {
      if (record.kind === 'webDomain') {
        return (target.domains ?? []).some((domain) => domainMatches(record.identifier, domain));
      }

      const bundleIdentifiers = [
        ...(target.iosBundleIdentifiers ?? []),
        ...(target.macosBundleIdentifiers ?? []),
        ...(target.androidPackageNames ?? []),
      ].map((bundleIdentifier) => bundleIdentifier.toLowerCase());
      return bundleIdentifiers.includes(identifier);
    })
    .map((target) => target.id);
}

function buildScreenTimeExportPayload({
  authorization,
  cloudSyncSummary,
  currency,
  date,
  detailedUsage,
  digestLabel,
  generatedAt,
  historyImportSummary,
  hourlyValue,
  limitMinutes,
  providerKind,
  targets,
}: {
  authorization: ScreenTimeAuthorization;
  cloudSyncSummary: RemoteDailyUsageResponse | null;
  currency: CurrencyCode;
  date: Date;
  detailedUsage: ScreenTimeDetailedUsage[];
  digestLabel: string;
  generatedAt: Date;
  historyImportSummary: BrowserHistoryImportSummary | null;
  hourlyValue: number;
  limitMinutes: number;
  providerKind: 'native' | 'mock';
  targets: TrackedTarget[];
}) {
  const totalMinutes = sumMinutes(targets);

  return {
    schema: 'tech.isolated.timemd.mobile.screen-time-export.v1',
    app: 'time.md mobile',
    generatedAt: generatedAt.toISOString(),
    localDate: localDateKey(date),
    platform: Platform.OS,
    provider: providerKind,
    authorization,
    settings: {
      currency,
      currencySymbol: currencySymbols[currency],
      hourlyValue,
      dailyLimitMinutes: limitMinutes,
      digestTime: digestLabel,
    },
    summary: {
      totalMinutes,
      totalCost: calculateCost(totalMinutes, hourlyValue),
      activeTargetCount: targets.filter((target) => target.enabled).length,
      targetCount: targets.length,
      detailedScreenTimeRows: detailedUsage.length,
    },
    targets: targets.map((target) => {
      const countedMinutes = target.enabled ? target.minutes : 0;
      return {
        id: target.id,
        type: target.type,
        name: target.name,
        subtitle: target.subtitle,
        enabled: target.enabled,
        minutes: target.minutes,
        countedMinutes,
        cost: calculateCost(countedMinutes, hourlyValue),
        sourceBreakdown: {
          deviceMinutes: localDeviceMinutes(target),
          historyMinutes: target.historyMinutes ?? 0,
          remoteMinutes: target.remoteMinutes ?? 0,
          dashboardSources: sourceMinutesForTarget(target),
        },
        identifiers: {
          androidPackageNames: target.androidPackageNames ?? [],
          iosBundleIdentifiers: target.iosBundleIdentifiers ?? [],
          macosBundleIdentifiers: target.macosBundleIdentifiers ?? [],
          domains: target.domains ?? [],
        },
      };
    }),
    detailedScreenTime: detailedUsage.map((record) => ({
      ...record,
      matchedTargetIds: matchedTargetIdsForDetailedUsage(record, targets),
    })),
    browserHistoryImport: historyImportSummary,
    cloudSync: cloudSyncSummary
      ? {
          localDate: cloudSyncSummary.localDate,
          generatedAtMs: cloudSyncSummary.generatedAtMs,
          totals: cloudSyncSummary.totals,
        }
      : null,
  };
}

const legacyPresetTargetIds = new Set([
  'reddit',
  'instagram',
  'tiktok',
  'facebook',
  'whatsapp',
  'youtube',
  'x',
  'safari-social',
  'news-feeds',
]);

function mergePersistedTargets(
  overrides: PersistedSettings['targets'] | undefined,
  includeDailyUsage: boolean,
): TrackedTarget[] {
  if (!overrides) {
    return [];
  }

  return overrides
    .filter((target) => !legacyPresetTargetIds.has(target.id) && typeof target.name === 'string')
    .map((target) => normalizePersistedTarget(target, includeDailyUsage))
    .sort(compareTargets);
}

function normalizePersistedTarget(target: PersistedTarget, includeDailyUsage: boolean): TrackedTarget {
  const type = target.type ?? 'app';
  const deviceMinutes = includeDailyUsage ? target.deviceMinutes ?? 0 : 0;
  const deviceSourceMinutes = includeDailyUsage ? target.deviceSourceMinutes : undefined;
  const historyMinutes = includeDailyUsage ? target.historyMinutes ?? 0 : 0;
  const remoteMinutesValue = includeDailyUsage ? target.remoteMinutes ?? 0 : 0;
  const remoteSourceMinutes = includeDailyUsage ? target.remoteSourceMinutes : undefined;
  const minutes = (type === 'website' ? Math.max(deviceMinutes, historyMinutes) : deviceMinutes + historyMinutes)
    + remoteMinutesValue;

  return {
    id: target.id,
    type,
    name: target.name ?? target.id,
    subtitle: target.subtitle ?? (type === 'website' ? 'Website activity' : 'Screen time'),
    icon: target.icon ?? (type === 'website' ? 'www' : '⌘'),
    accent: target.accent ?? (type === 'website' ? colors.teal700 : colors.gray1000),
    enabled: typeof target.enabled === 'boolean' ? target.enabled : type === 'app',
    minutes,
    deviceMinutes,
    deviceSourceMinutes,
    historyMinutes,
    remoteMinutes: remoteMinutesValue,
    remoteSourceMinutes,
    androidPackageNames: target.androidPackageNames,
    iosBundleIdentifiers: target.iosBundleIdentifiers,
    macosBundleIdentifiers: target.macosBundleIdentifiers,
    domains: target.domains,
  };
}

function localDeviceMinutes(target: TrackedTarget): number {
  return target.deviceMinutes ?? Math.max(0, target.minutes - (target.historyMinutes ?? 0) - (target.remoteMinutes ?? 0));
}

function totalTargetMinutes(target: TrackedTarget, parts: { deviceMinutes?: number; historyMinutes?: number; remoteMinutes?: number } = {}): number {
  const deviceMinutes = parts.deviceMinutes ?? localDeviceMinutes(target);
  const historyMinutes = parts.historyMinutes ?? target.historyMinutes ?? 0;
  const cloudMinutes = parts.remoteMinutes ?? target.remoteMinutes ?? 0;
  const localMinutes = target.type === 'website'
    ? Math.max(deviceMinutes, historyMinutes)
    : deviceMinutes + historyMinutes;
  return localMinutes + cloudMinutes;
}

function localShareableMinutes(target: TrackedTarget): number {
  const deviceMinutes = localDeviceMinutes(target);
  const historyMinutes = target.historyMinutes ?? 0;
  return target.type === 'website'
    ? Math.max(deviceMinutes, historyMinutes)
    : deviceMinutes + historyMinutes;
}

function withDeviceMinutes(
  target: TrackedTarget,
  deviceMinutes: number,
  deviceSourceMinutes?: Partial<UsageSourceMinutes>,
): TrackedTarget {
  return {
    ...target,
    deviceMinutes,
    deviceSourceMinutes,
    minutes: totalTargetMinutes(target, { deviceMinutes }),
  };
}

function withHistoryMinutes(target: TrackedTarget, historyMinutes: number): TrackedTarget {
  return {
    ...target,
    historyMinutes,
    minutes: totalTargetMinutes(target, { historyMinutes }),
  };
}

function withRemoteMinutes(
  target: TrackedTarget,
  cloudMinutes: number,
  remoteSourceMinutes?: Partial<UsageSourceMinutes>,
): TrackedTarget {
  return {
    ...target,
    remoteMinutes: cloudMinutes,
    remoteSourceMinutes: remoteSourceMinutes ?? (cloudMinutes > 0
      ? { [target.type === 'website' ? 'web' : 'mac']: cloudMinutes }
      : undefined),
    minutes: totalTargetMinutes(target, { remoteMinutes: cloudMinutes }),
  };
}

function withoutDailyUsage(target: TrackedTarget): TrackedTarget {
  return {
    ...target,
    minutes: 0,
    deviceMinutes: 0,
    deviceSourceMinutes: undefined,
    historyMinutes: 0,
    remoteMinutes: 0,
    remoteSourceMinutes: undefined,
    sourceMinutes: undefined,
  };
}

function compareTargets(left: TrackedTarget, right: TrackedTarget): number {
  if (left.type !== right.type) {
    return left.type === 'app' ? -1 : 1;
  }
  return right.minutes - left.minutes || left.name.localeCompare(right.name);
}

function targetFromScreenTimeUsage(item: ScreenTimeUsage): TrackedTarget {
  const isWebsite = item.type === 'website';
  const name = item.displayName || item.name || item.identifier;
  const subtitleParts = [item.category, item.identifier !== name ? item.identifier : undefined].filter(Boolean);

  return {
    id: item.targetId,
    type: item.type,
    name,
    subtitle: subtitleParts.join(' · ') || (isWebsite ? 'Website activity' : 'Screen time'),
    icon: isWebsite ? 'www' : (name.trim().charAt(0).toUpperCase() || '⌘'),
    accent: isWebsite ? colors.teal700 : colors.gray1000,
    enabled: !isWebsite,
    minutes: item.minutes,
    deviceMinutes: item.minutes,
    deviceSourceMinutes: item.sourceMinutes,
    historyMinutes: 0,
    remoteMinutes: 0,
    androidPackageNames: Platform.OS === 'android' && !isWebsite ? [item.identifier] : undefined,
    iosBundleIdentifiers: Platform.OS === 'ios' && !isWebsite ? [item.identifier] : undefined,
    domains: isWebsite ? [normalizeDomainName(item.identifier)] : undefined,
  };
}

function mergeDeviceUsage(targets: TrackedTarget[], usage: ScreenTimeUsage[]): TrackedTarget[] {
  const usageById = new Map(usage.map((item) => [item.targetId, item]));
  const existingIds = new Set(targets.map((target) => target.id));
  const merged = targets.map((target) => {
    const item = usageById.get(target.id);
    if (!item) {
      return withDeviceMinutes(target, 0);
    }

    const discovered = targetFromScreenTimeUsage(item);
    const discoveredName = isBundleIdentifierLabel(discovered.name, item.identifier)
      && !isBundleIdentifierLabel(target.name, item.identifier)
      ? target.name
      : discovered.name;
    return withDeviceMinutes({
      ...target,
      name: discoveredName,
      subtitle: discovered.subtitle,
      androidPackageNames: discovered.androidPackageNames ?? target.androidPackageNames,
      iosBundleIdentifiers: discovered.iosBundleIdentifiers ?? target.iosBundleIdentifiers,
      domains: discovered.domains ?? target.domains,
    }, item.minutes, discovered.deviceSourceMinutes);
  });
  const discovered = usage
    .filter((item) => item.minutes > 0 && !existingIds.has(item.targetId))
    .map(targetFromScreenTimeUsage);

  return [...merged, ...discovered].sort(compareTargets);
}

function targetFromHistoryEstimate(estimate: BrowserHistoryTargetEstimate): TrackedTarget {
  const domain = estimate.domains[0] ?? estimate.targetId.replace(/^web:/, '');
  return {
    id: estimate.targetId,
    type: 'website',
    name: domain,
    subtitle: `${estimate.visits} browser visit${estimate.visits === 1 ? '' : 's'}`,
    icon: 'www',
    accent: colors.teal700,
    enabled: false,
    minutes: estimate.minutes,
    deviceMinutes: 0,
    historyMinutes: estimate.minutes,
    remoteMinutes: 0,
    domains: [domain],
  };
}

function mergeBrowserHistory(targets: TrackedTarget[], estimates: BrowserHistoryTargetEstimate[]): TrackedTarget[] {
  const estimatesById = new Map(estimates.map((estimate) => [estimate.targetId, estimate]));
  const existingIds = new Set(targets.map((target) => target.id));
  const merged = targets.map((target) => {
    const estimate = estimatesById.get(target.id);
    const updated = withHistoryMinutes(target, estimate?.minutes ?? 0);
    return estimate
      ? { ...updated, subtitle: `${estimate.visits} browser visit${estimate.visits === 1 ? '' : 's'}` }
      : updated;
  });
  const discovered = estimates
    .filter((estimate) => estimate.minutes > 0 && !existingIds.has(estimate.targetId))
    .map(targetFromHistoryEstimate);

  return [...merged, ...discovered].sort(compareTargets);
}

function authorizationLabel(kind: 'native' | 'mock', authorization: ScreenTimeAuthorization): string {
  if (kind === 'mock') {
    return 'Demo Data';
  }

  switch (authorization) {
    case 'authorized':
      return Platform.OS === 'android' ? 'Live Android Usage' : 'Live Apple Devices';
    case 'authorizedLimited':
      return 'iOS Limited';
    case 'denied':
      return 'Permission Needed';
    case 'notDetermined':
      return 'Enable Access';
    case 'unavailable':
      return 'Unavailable';
  }
}

function canReadNativeUsage(kind: 'native' | 'mock', authorization: ScreenTimeAuthorization): boolean {
  return kind === 'mock' || authorization === 'authorized';
}

function screenTimeAccessMessage(authorization: ScreenTimeAuthorization): string {
  if (Platform.OS === 'android') {
    return 'Choose time.md in Usage Access, turn access on, then return and sync again.';
  }

  if (authorization === 'authorizedLimited') {
    return 'Screen Time permission is granted, but iOS has not granted app-and-website usage data access. Rebuild/reinstall with the Family Controls App and Website Usage entitlement and a matching provisioning profile, then request access again.';
  }

  return 'Grant Screen Time data access, then return and sync again. To include iPad, Mac, and other Apple devices, enable Screen Time “Share Across Devices” in Settings on those devices.';
}

function remoteSourceMinutesForEntry(entry: RemoteDailyUsageTotal): UsageSourceMinutes {
  const totalMinutes = remoteMinutes(entry.durationMs);
  const result = emptySourceMinutes();
  const sourceDuration = entry.sources ?? {};
  result.mac = Math.max(0, Number(sourceDuration.macos ?? 0) / 60_000);
  result.web = Math.max(0, Number(sourceDuration.chrome ?? 0) / 60_000);
  result.mobile = Math.max(0, Number(sourceDuration.ios ?? 0) / 60_000);

  const manualMinutes = Math.max(0, Number(sourceDuration.manual ?? 0) / 60_000);
  if (manualMinutes > 0) {
    result[entry.targetType === 'website' ? 'web' : 'mac'] += manualMinutes;
  }

  const classifiedMinutes = sumSourceMinutes(result);
  if (classifiedMinutes <= 0) {
    result[entry.targetType === 'website' ? 'web' : 'mac'] = totalMinutes;
    return result;
  }

  if (classifiedMinutes < totalMinutes) {
    result[entry.targetType === 'website' ? 'web' : 'mac'] += totalMinutes - classifiedMinutes;
  } else if (classifiedMinutes > totalMinutes && totalMinutes > 0) {
    const scale = totalMinutes / classifiedMinutes;
    for (const source of allUsageSources) {
      result[source] *= scale;
    }
  }

  return result;
}

function remoteUsageByTarget(response: RemoteDailyUsageResponse): Map<string, { minutes: number; sources: UsageSourceMinutes }> {
  return new Map(response.totals.map((entry) => [entry.targetId, {
    minutes: remoteMinutes(entry.durationMs),
    sources: remoteSourceMinutesForEntry(entry),
  }]));
}

function remoteTargetFromEntry(entry: RemoteDailyUsageTotal): TrackedTarget {
  const cloudMinutes = remoteMinutes(entry.durationMs);
  const remoteSourceMinutes = remoteSourceMinutesForEntry(entry);
  const isWebsite = entry.targetType === 'website';
  const subtitleParts = [
    entry.domain || entry.bundleIdentifier || 'Cloud sync',
    sourceSummary(entry.sources),
  ].filter(Boolean);

  return {
    id: entry.targetId,
    type: entry.targetType,
    name: entry.targetName || entry.targetId,
    subtitle: subtitleParts.join(' · ') || 'From Mac or Chrome',
    icon: isWebsite ? 'www' : '⌘',
    accent: isWebsite ? colors.teal700 : colors.gray1000,
    enabled: !isWebsite,
    minutes: cloudMinutes,
    deviceMinutes: 0,
    historyMinutes: 0,
    remoteMinutes: cloudMinutes,
    remoteSourceMinutes,
    macosBundleIdentifiers: entry.bundleIdentifier ? [entry.bundleIdentifier] : undefined,
    domains: entry.domain ? [entry.domain] : undefined,
  };
}

function mergeRemoteTargets(targets: TrackedTarget[], response: RemoteDailyUsageResponse): TrackedTarget[] {
  const usageByTarget = remoteUsageByTarget(response);
  const existingIds = new Set(targets.map((target) => target.id));
  const merged = targets.map((target) => {
    const usage = usageByTarget.get(target.id);
    return withRemoteMinutes(target, usage?.minutes ?? 0, usage?.sources);
  });
  const remoteOnlyTargets = response.totals
    .filter((entry) => !existingIds.has(entry.targetId) && remoteMinutes(entry.durationMs) > 0)
    .map((entry) => remoteTargetFromEntry(entry));

  return [...merged, ...remoteOnlyTargets].sort(compareTargets);
}

function sourceSummary(sources: RemoteDailyUsageTotal['sources']): string | undefined {
  if (!sources) {
    return undefined;
  }
  const activeSources = Object.entries(sources)
    .filter(([, durationMs]) => (durationMs ?? 0) > 0)
    .map(([source]) => (source === 'macos' ? 'Mac' : source === 'chrome' ? 'Chrome' : source));
  return activeSources.length > 0 ? activeSources.join(' + ') : undefined;
}

async function buildICloudDailySnapshot(date: Date, targets: TrackedTarget[]): Promise<TimeMdCloudSyncDailySnapshot> {
  const sourceDeviceId = await getICloudDeviceId();
  const localDay = localDateKey(date);
  const dayStart = new Date(date);
  dayStart.setHours(0, 0, 0, 0);

  const entries = targets
    .map<TimeMdCloudSyncUsageEntry | null>((target) => {
      const minutes = localShareableMinutes(target);
      if (minutes <= 0) {
        return null;
      }

      const appIdentifier = target.iosBundleIdentifiers?.[0]
        ?? target.androidPackageNames?.[0]
        ?? target.macosBundleIdentifiers?.[0]
        ?? target.name;

      return {
        id: `target-${target.id}`,
        sourceDeviceId,
        sourcePlatform: Platform.OS,
        streamType: target.type === 'website' ? 'web_usage' : 'app_usage',
        appName: appIdentifier,
        startTime: dayStart.toISOString(),
        durationSeconds: Math.round(minutes * 60),
        url: target.domains?.[0] ? `https://${target.domains[0]}` : undefined,
        title: target.name,
        metadataHash: `target:${target.id}`,
      };
    })
    .filter((entry): entry is TimeMdCloudSyncUsageEntry => Boolean(entry));

  return {
    schema: 'tech.isolated.timemd.cloudkit.daily-usage.v1',
    schemaVersion: 1,
    app: 'time.md mobile',
    generatedAt: new Date().toISOString(),
    localDay,
    sourceDeviceId,
    sourcePlatform: Platform.OS,
    entries,
  };
}

function parseICloudSnapshot(payloadJson: string): TimeMdCloudSyncDailySnapshot | null {
  let value: unknown;
  try {
    value = JSON.parse(payloadJson);
  } catch {
    return null;
  }

  if (!isUnknownRecord(value)
    || value.schema !== 'tech.isolated.timemd.cloudkit.daily-usage.v1'
    || value.schemaVersion !== 1
    || typeof value.sourceDeviceId !== 'string'
    || typeof value.sourcePlatform !== 'string'
    || typeof value.localDay !== 'string'
    || !Array.isArray(value.entries)) {
    return null;
  }

  const sourceDeviceId = value.sourceDeviceId;
  const sourcePlatform = value.sourcePlatform;
  const entries = value.entries.flatMap<TimeMdCloudSyncUsageEntry>((entry) => {
    if (!isUnknownRecord(entry)
      || typeof entry.id !== 'string'
      || typeof entry.appName !== 'string'
      || typeof entry.streamType !== 'string'
      || typeof entry.durationSeconds !== 'number'
      || !Number.isFinite(entry.durationSeconds)) {
      return [];
    }

    return [{
      id: entry.id,
      sourceDeviceId: typeof entry.sourceDeviceId === 'string' ? entry.sourceDeviceId : sourceDeviceId,
      sourcePlatform: typeof entry.sourcePlatform === 'string' ? entry.sourcePlatform : sourcePlatform,
      streamType: entry.streamType,
      appName: entry.appName,
      startTime: typeof entry.startTime === 'string' ? entry.startTime : '',
      durationSeconds: Math.max(0, entry.durationSeconds),
      url: typeof entry.url === 'string' ? entry.url : undefined,
      title: typeof entry.title === 'string' ? entry.title : undefined,
      metadataHash: typeof entry.metadataHash === 'string' ? entry.metadataHash : undefined,
    }];
  });

  return {
    schema: 'tech.isolated.timemd.cloudkit.daily-usage.v1',
    schemaVersion: 1,
    app: typeof value.app === 'string' ? value.app : 'time.md',
    generatedAt: typeof value.generatedAt === 'string' ? value.generatedAt : '',
    localDay: value.localDay,
    sourceDeviceId,
    sourcePlatform,
    sourceAppVersion: typeof value.sourceAppVersion === 'string' ? value.sourceAppVersion : undefined,
    entries,
  };
}

function isUnknownRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function iCloudSourceForEntry(entry: TimeMdCloudSyncUsageEntry): UsageSource {
  const streamType = entry.streamType.toLowerCase();
  if (Boolean(entry.url) || streamType.includes('web')) {
    return 'web';
  }
  return entry.sourcePlatform.toLowerCase().includes('mac') ? 'mac' : 'mobile';
}

function iCloudMinutesByTarget(
  envelopes: ICloudSnapshotEnvelope[],
  targets: TrackedTarget[],
  localDeviceId: string,
): {
  minutesByTarget: Map<string, number>;
  sourceMinutesByTarget: Map<string, UsageSourceMinutes>;
  remoteTargets: TrackedTarget[];
  pulledSnapshots: number;
  pulledMinutes: number;
} {
  const secondsByTarget = new Map<string, number>();
  const secondsBySourceAndTarget = new Map<string, UsageSourceMinutes>();
  const remoteTargetsById = new Map<string, TrackedTarget>();
  let pulledSnapshots = 0;

  for (const envelope of envelopes) {
    const snapshot = parseICloudSnapshot(envelope.payloadJson);
    if (!snapshot || snapshot.sourceDeviceId === localDeviceId) {
      continue;
    }

    pulledSnapshots += 1;
    for (const entry of snapshot.entries ?? []) {
      const matchedTargetId = targetIdForICloudEntry(entry, targets);
      const targetId = matchedTargetId ?? iCloudTargetIdForEntry(entry);
      const seconds = Math.max(0, Number(entry.durationSeconds) || 0);
      const source = iCloudSourceForEntry(entry);
      secondsByTarget.set(targetId, (secondsByTarget.get(targetId) ?? 0) + seconds);
      const sourceSeconds = secondsBySourceAndTarget.get(targetId) ?? emptySourceMinutes();
      sourceSeconds[source] += seconds;
      secondsBySourceAndTarget.set(targetId, sourceSeconds);

      if (!matchedTargetId && !remoteTargetsById.has(targetId)) {
        remoteTargetsById.set(targetId, iCloudTargetFromEntry(entry, targetId));
      }
    }
  }

  const minutesByTarget = new Map(
    [...secondsByTarget].map(([targetId, seconds]) => [targetId, Math.max(0, Math.round(seconds / 60))]),
  );
  const sourceMinutesByTarget = new Map(
    [...secondsBySourceAndTarget].map(([targetId, sourceSeconds]) => {
      const rawMinutes = {
        mac: Math.max(0, sourceSeconds.mac / 60),
        web: Math.max(0, sourceSeconds.web / 60),
        mobile: Math.max(0, sourceSeconds.mobile / 60),
      };
      const classifiedMinutes = sumSourceMinutes(rawMinutes);
      const totalMinutes = minutesByTarget.get(targetId) ?? 0;
      const scale = classifiedMinutes > 0 ? totalMinutes / classifiedMinutes : 0;
      return [targetId, {
        mac: rawMinutes.mac * scale,
        web: rawMinutes.web * scale,
        mobile: rawMinutes.mobile * scale,
      }];
    }),
  );
  const remoteTargets = [...remoteTargetsById.values()].map((target) => {
    const minutes = minutesByTarget.get(target.id) ?? 0;
    return {
      ...target,
      minutes,
      remoteMinutes: minutes,
      remoteSourceMinutes: sourceMinutesByTarget.get(target.id),
    };
  });
  const pulledMinutes = [...minutesByTarget.values()].reduce((total, minutes) => total + minutes, 0);

  return { minutesByTarget, sourceMinutesByTarget, remoteTargets, pulledSnapshots, pulledMinutes };
}

function iCloudTargetIdForEntry(entry: TimeMdCloudSyncUsageEntry): string {
  const domain = entry.url ? normalizeDomainName(entry.url) : '';
  const isWebsite = Boolean(domain) || entry.streamType.toLowerCase().includes('web');
  const rawIdentifier = domain || entry.appName.trim().toLowerCase() || entry.id.trim().toLowerCase() || 'unknown';
  const identifier = rawIdentifier.replace(/[^a-z0-9._-]+/g, '-').slice(0, 120) || 'unknown';
  return `icloud:${isWebsite ? 'website' : 'app'}:${identifier}`;
}

function iCloudTargetFromEntry(entry: TimeMdCloudSyncUsageEntry, targetId: string): TrackedTarget {
  const domain = entry.url ? normalizeDomainName(entry.url) : undefined;
  const isWebsite = Boolean(domain) || entry.streamType.toLowerCase().includes('web');
  const source = entry.sourcePlatform || 'remote device';

  return {
    id: targetId,
    type: isWebsite ? 'website' : 'app',
    name: domain || (isWebsite
      ? entry.title || entry.appName || 'Unknown website'
      : friendlyAppNameFromBundleIdentifier(entry.appName || 'Unknown app')),
    subtitle: `${entry.appName ? `${entry.appName} · ` : ''}${source} via iCloud`,
    icon: isWebsite ? 'www' : '⌘',
    accent: isWebsite ? colors.teal700 : colors.gray1000,
    enabled: !isWebsite,
    minutes: 0,
    deviceMinutes: 0,
    historyMinutes: 0,
    remoteMinutes: 0,
    macosBundleIdentifiers: !isWebsite && entry.appName ? [entry.appName] : undefined,
    domains: domain ? [domain] : undefined,
  };
}

function mergeICloudTargets(
  targets: TrackedTarget[],
  result: ReturnType<typeof iCloudMinutesByTarget>,
): TrackedTarget[] {
  const existingIds = new Set(targets.map((target) => target.id));
  const merged = targets.map((target) => withRemoteMinutes(
    target,
    result.minutesByTarget.get(target.id) ?? 0,
    result.sourceMinutesByTarget.get(target.id),
  ));
  const newRemoteTargets = result.remoteTargets.filter((target) => !existingIds.has(target.id));
  return [...merged, ...newRemoteTargets].sort(compareTargets);
}

function iCloudStatusLabel(status: ICloudAccountStatus | 'notChecked'): string {
  switch (status) {
    case 'available':
      return 'iCloud is available.';
    case 'couldNotDetermine':
      return 'iCloud status could not be determined.';
    case 'noAccount':
      return 'No iCloud account is signed in on this device.';
    case 'restricted':
      return 'iCloud is restricted on this device.';
    case 'temporarilyUnavailable':
      return 'iCloud is temporarily unavailable.';
    case 'unavailable':
      return 'iCloud sync is unavailable in this build.';
    case 'unknown':
      return 'iCloud returned an unknown status.';
    case 'notChecked':
      return 'iCloud status has not been checked.';
  }
}

function targetIdForICloudEntry(entry: TimeMdCloudSyncUsageEntry, targets: TrackedTarget[]): string | null {
  const metadataTargetId = entry.metadataHash?.startsWith('target:') ? entry.metadataHash.slice('target:'.length) : null;
  if (metadataTargetId && targets.some((target) => target.id === metadataTargetId)) {
    return metadataTargetId;
  }

  const appName = entry.appName.toLowerCase();
  const domain = entry.url ? normalizeDomainName(entry.url) : undefined;

  return targets.find((target) => {
    if (target.name.toLowerCase() === appName || target.id.toLowerCase() === appName) {
      return true;
    }

    const bundleIdentifiers = [
      ...(target.iosBundleIdentifiers ?? []),
      ...(target.macosBundleIdentifiers ?? []),
      ...(target.androidPackageNames ?? []),
    ].map((identifier) => identifier.toLowerCase());
    if (bundleIdentifiers.includes(appName)) {
      return true;
    }

    return Boolean(domain && (target.domains ?? []).some((targetDomain) => domainMatches(domain, targetDomain)));
  })?.id ?? null;
}

export default function App() {
  const provider = useMemo(() => getScreenTimeProvider(), []);
  const [activeTab, setActiveTab] = useState<AppTab>('overview');
  const [targets, setTargets] = useState<TrackedTarget[]>([]);
  const [hourlyValue, setHourlyValue] = useState('300');
  const [currency, setCurrency] = useState<CurrencyCode>('INR');
  const [dailyLimitHours, setDailyLimitHours] = useState('2');
  const [digestTime, setDigestTime] = useState('21:30');
  const [authorization, setAuthorization] = useState<ScreenTimeAuthorization>('notDetermined');
  const [historyImportSummary, setHistoryImportSummary] = useState<BrowserHistoryImportSummary | null>(null);
  const [syncApiUrl, setSyncApiUrl] = useState('');
  const [syncToken, setSyncToken] = useState('');
  const [cloudSyncSummary, setCloudSyncSummary] = useState<RemoteDailyUsageResponse | null>(null);
  const [dailyTotals, setDailyTotals] = useState<Record<string, number>>({});
  const [usageArchive, setUsageArchive] = useState<UsageArchive>({});
  const [usageRange, setUsageRange] = useState<UsageRange>('day');
  const [usageSources, setUsageSources] = useState<Set<UsageSource>>(() => new Set(allUsageSources));
  const [observedSources, setObservedSources] = useState<Set<UsageSource>>(() => new Set());
  const [hourlyMinutes, setHourlyMinutes] = useState<number[]>(() => Array.from({ length: 24 }, () => 0));
  const [hydrated, setHydrated] = useState(false);
  const [syncing, setSyncing] = useState(false);
  const [importingHistory, setImportingHistory] = useState(false);
  const [cloudSyncing, setCloudSyncing] = useState(false);
  const [iCloudSyncing, setICloudSyncing] = useState(false);
  const [iCloudSyncEnabled, setICloudSyncEnabled] = useState(false);
  const [iCloudSyncSummary, setICloudSyncSummary] = useState<ICloudSyncSummary | null>(null);
  const [exportingScreenTime, setExportingScreenTime] = useState(false);
  const [screenTimeExportSummary, setScreenTimeExportSummary] = useState<ScreenTimeExportSummary | null>(null);
  const targetsRef = useRef(targets);
  const didResolveStoredAppNamesRef = useRef(false);
  const activeLocalDayRef = useRef(localDateKey(new Date()));

  const rate = parsePositiveNumber(hourlyValue, 0);
  const limitMinutes = Math.round(parsePositiveNumber(dailyLimitHours, 0) * 60);
  const totalMinutes = sumMinutes(targets);
  const totalCost = calculateCost(totalMinutes, rate);
  const currentSnapshot = useMemo(
    () => createDailyUsageSnapshot(localDateKey(new Date()), targets, hourlyMinutes, observedSources),
    [hourlyMinutes, observedSources, targets],
  );
  const effectiveUsageArchive = useMemo(
    () => withUsageSnapshot(usageArchive, currentSnapshot),
    [currentSnapshot, usageArchive],
  );
  const filteredUsage = useMemo(
    () => aggregateFilteredUsage({
      archive: effectiveUsageArchive,
      currentTargets: targets,
      legacyDailyTotals: dailyTotals,
      range: usageRange,
      selectedSources: usageSources,
    }),
    [dailyTotals, effectiveUsageArchive, targets, usageRange, usageSources],
  );
  const filteredTotalMinutes = filteredUsage.totalMinutes;
  const filteredTotalCost = calculateCost(filteredTotalMinutes, rate);
  const allSourcesSelected = allUsageSources.every((source) => usageSources.has(source));
  const revealsObservedWebsites = !allSourcesSelected && usageSources.has('web');
  const projectionMinutes = dailyProjection(filteredTotalMinutes);
  const projectionCost = calculateCost(projectionMinutes, rate);
  const attributedTargets = filteredUsage.targets.filter((target) => target.id !== '__legacy-unattributed-history');
  const maxTargetMinutes = Math.max(1, ...attributedTargets.map((target) => target.minutes));
  const progress = limitMinutes > 0 ? Math.min(filteredTotalMinutes / limitMinutes, 1) : 0;
  const overLimit = limitMinutes > 0 && filteredTotalMinutes > limitMinutes;
  const digest = parseDigestTime(digestTime);
  const apps = attributedTargets.filter((target) => target.type === 'app' && target.minutes > 0);
  const websites = attributedTargets.filter((target) => target.type === 'website' && target.minutes > 0);
  const activeTargetCount = attributedTargets.filter(
    (target) => (target.includedInFilteredTotal ?? target.enabled) && target.minutes > 0,
  ).length;
  const cloudConfigured = hasSyncConfig(syncApiUrl, syncToken);
  const iCloudSupported = isICloudSyncAvailable();
  const cloudMinutes = cloudSyncSummary ? remoteMinutes(cloudSyncSummary.totals.reduce((total, entry) => total + entry.durationMs, 0)) : 0;
  const needsNativeAccess = provider.kind === 'native' && !canReadNativeUsage(provider.kind, authorization);
  const statusLabel = authorizationLabel(provider.kind, authorization);
  const accessButtonLabel = authorization === 'authorizedLimited' ? 'Complete Access' : 'Enable Access';

  function targetsForCurrentDay(date: Date = new Date()): TrackedTarget[] {
    const localDay = localDateKey(date);
    if (activeLocalDayRef.current === localDay) {
      return targetsRef.current;
    }

    const resetTargets = targetsRef.current.map(withoutDailyUsage);
    activeLocalDayRef.current = localDay;
    targetsRef.current = resetTargets;
    setTargets(resetTargets);
    return resetTargets;
  }

  useEffect(() => {
    let mounted = true;

    async function hydrateSettings() {
      try {
        const [stored, ...legacyValues] = await Promise.all([
          AsyncStorage.getItem(SETTINGS_KEY),
          ...LEGACY_SETTINGS_KEYS.map((key) => AsyncStorage.getItem(key)),
        ]);
        const serialized = stored ?? legacyValues.find((value) => value !== null);
        if (!serialized || !mounted) {
          return;
        }

        const parsed = JSON.parse(serialized) as Partial<PersistedSettings>;
        if (typeof parsed.hourlyValue === 'string') {
          setHourlyValue(parsed.hourlyValue);
        }
        if (parsed.currency && currencies.includes(parsed.currency)) {
          setCurrency(parsed.currency);
        }
        if (typeof parsed.dailyLimitHours === 'string') {
          setDailyLimitHours(parsed.dailyLimitHours);
        }
        if (typeof parsed.digestTime === 'string') {
          setDigestTime(parsed.digestTime);
        }
        if (typeof parsed.syncApiUrl === 'string') {
          setSyncApiUrl(parsed.syncApiUrl);
        }
        if (typeof parsed.syncToken === 'string') {
          setSyncToken(parsed.syncToken);
        }
        if (typeof parsed.iCloudSyncEnabled === 'boolean') {
          setICloudSyncEnabled(parsed.iCloudSyncEnabled);
        }
        if (parsed.dailyTotals && typeof parsed.dailyTotals === 'object') {
          setDailyTotals(Object.fromEntries(
            Object.entries(parsed.dailyTotals)
              .filter(([, minutes]) => typeof minutes === 'number' && Number.isFinite(minutes) && minutes >= 0),
          ));
        }
        const sanitizedArchive = sanitizeUsageArchive(parsed.usageArchive);
        setUsageArchive(sanitizedArchive);
        const observedToday = sanitizedArchive[localDateKey(new Date())]?.observedSources ?? [];
        setObservedSources(new Set(observedToday));
        if (parsed.usageRange && ['day', 'week', 'month', 'year'].includes(parsed.usageRange)) {
          setUsageRange(parsed.usageRange);
        }
        if (Array.isArray(parsed.usageSources)) {
          const validSources = parsed.usageSources.filter(
            (source): source is UsageSource => allUsageSources.includes(source),
          );
          if (validSources.length > 0) {
            setUsageSources(new Set(validSources));
          }
        }
        const isCurrentDay = Boolean(stored) && parsed.localDay === localDateKey(new Date());
        const hydratedTargets = mergePersistedTargets(parsed.targets, isCurrentDay);
        setTargets(hydratedTargets);
        if (isCurrentDay && observedToday.length === 0) {
          const inferredSources = allUsageSources.filter((source) =>
            hydratedTargets.some((target) => sourceMinutesForTarget(target)[source] > 0),
          );
          if (inferredSources.length > 0) {
            setObservedSources(new Set(inferredSources));
          }
        }
      } catch (error) {
        console.warn('Failed to hydrate time.md settings', error);
      } finally {
        if (mounted) {
          setHydrated(true);
        }
      }
    }

    hydrateSettings();
    provider.getAuthorizationStatus().then(setAuthorization).catch(() => setAuthorization('unavailable'));

    return () => {
      mounted = false;
    };
  }, [provider]);

  useEffect(() => {
    if (!hydrated) {
      return;
    }

    const settings: PersistedSettings = {
      hourlyValue,
      currency,
      dailyLimitHours,
      digestTime,
      syncApiUrl,
      syncToken,
      iCloudSyncEnabled,
      localDay: localDateKey(new Date()),
      dailyTotals,
      usageArchive,
      usageRange,
      usageSources: allUsageSources.filter((source) => usageSources.has(source)),
      targets: targets.map((target) => ({
        id: target.id,
        type: target.type,
        name: target.name,
        subtitle: target.subtitle,
        icon: target.icon,
        accent: target.accent,
        enabled: target.enabled,
        minutes: target.minutes,
        deviceMinutes: target.deviceMinutes,
        deviceSourceMinutes: target.deviceSourceMinutes,
        historyMinutes: target.historyMinutes,
        remoteMinutes: target.remoteMinutes,
        remoteSourceMinutes: target.remoteSourceMinutes,
        androidPackageNames: target.androidPackageNames,
        iosBundleIdentifiers: target.iosBundleIdentifiers,
        macosBundleIdentifiers: target.macosBundleIdentifiers,
        domains: target.domains,
      })),
    };

    AsyncStorage.setItem(SETTINGS_KEY, JSON.stringify(settings)).catch((error) => {
      console.warn('Failed to persist time.md settings', error);
    });
  }, [currency, dailyLimitHours, dailyTotals, digestTime, hourlyValue, hydrated, iCloudSyncEnabled, syncApiUrl, syncToken, targets, usageArchive, usageRange, usageSources]);

  useEffect(() => {
    targetsRef.current = targets;
  }, [targets]);

  useEffect(() => {
    if (!hydrated || Platform.OS !== 'ios' || didResolveStoredAppNamesRef.current) {
      return;
    }
    didResolveStoredAppNamesRef.current = true;
    let cancelled = false;
    const bundleIdentifiers = targetsRef.current.flatMap((target) => [
      ...(target.iosBundleIdentifiers ?? []),
      ...(target.macosBundleIdentifiers ?? []),
    ]);

    resolveIOSAppNames(bundleIdentifiers).then((resolvedNames) => {
      if (cancelled || resolvedNames.size === 0) {
        return;
      }
      setTargets((currentTargets) => currentTargets.map((target) => {
        const matchingIdentifier = [
          ...(target.iosBundleIdentifiers ?? []),
          ...(target.macosBundleIdentifiers ?? []),
        ].find((identifier) => isBundleIdentifierLabel(target.name, identifier));
        if (!matchingIdentifier) {
          return target;
        }
        const resolvedName = resolvedNames.get(matchingIdentifier.trim().toLowerCase());
        return resolvedName ? { ...target, name: resolvedName } : target;
      }));
    }).catch((error) => {
      console.warn('Failed to resolve stored iOS app names', error);
    });

    return () => {
      cancelled = true;
    };
  }, [hydrated]);

  useEffect(() => {
    if (!hydrated) {
      return;
    }
    setUsageArchive((current) => withUsageSnapshot(current, currentSnapshot));
  }, [currentSnapshot, hydrated]);

  useEffect(() => {
    if (!hydrated) {
      return;
    }

    const today = localDateKey(new Date());
    setDailyTotals((current) => {
      if (current[today] === Math.max(0, Math.round(totalMinutes))) {
        return current;
      }
      return withDailyTotal(current, today, totalMinutes);
    });
  }, [hydrated, totalMinutes]);

  useEffect(() => {
    if (!hydrated || !canReadNativeUsage(provider.kind, authorization)) {
      return;
    }

    let cancelled = false;
    let lastAttemptAt = 0;

    async function refreshDeviceUsage(reason: 'initial' | 'interval' | 'active') {
      const now = Date.now();
      if (reason === 'active' && now - lastAttemptAt < AUTO_DEVICE_ACTIVE_THROTTLE_MS) {
        return;
      }
      lastAttemptAt = now;

      try {
        const date = new Date();
        const detailedUsagePromise = provider.getDetailedUsage
          ? provider.getDetailedUsage(date).catch((error) => {
              console.warn('Failed to refresh detailed hourly usage', error);
              return [];
            })
          : Promise.resolve<ScreenTimeDetailedUsage[]>([]);
        const [usage, detailedUsage] = await Promise.all([
          provider.getDailyUsage(date),
          detailedUsagePromise,
        ]);
        if (!cancelled && isCurrentLocalDay(date)) {
          markUsageSourcesObserved(
            provider.kind === 'mock' ? ['mobile', 'web'] : Platform.OS === 'ios' ? allUsageSources : ['mobile'],
          );
          const localDay = localDateKey(date);
          const dayChanged = activeLocalDayRef.current !== localDay;
          activeLocalDayRef.current = localDay;
          setTargets((currentTargets) =>
            mergeDeviceUsage(dayChanged ? currentTargets.map(withoutDailyUsage) : currentTargets, usage),
          );
          setHourlyMinutes(hourlyMinutesFromDetailedUsage(detailedUsage, date, targetsRef.current));
        }
      } catch (error) {
        if (!cancelled) {
          console.warn('Failed to refresh device usage', error);
        }
      }
    }

    void refreshDeviceUsage('initial');
    const intervalId = setInterval(() => void refreshDeviceUsage('interval'), AUTO_DEVICE_REFRESH_MS);
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'active') {
        void refreshDeviceUsage('active');
      }
    });

    return () => {
      cancelled = true;
      clearInterval(intervalId);
      subscription.remove();
    };
  }, [authorization, hydrated, provider]);

  useEffect(() => {
    if (!hydrated || !cloudConfigured) {
      return;
    }

    let cancelled = false;
    let lastAttemptAt = 0;

    async function autoPullCloudUsage(reason: 'initial' | 'interval' | 'active') {
      const now = Date.now();
      if (reason === 'active' && now - lastAttemptAt < AUTO_CLOUD_ACTIVE_THROTTLE_MS) {
        return;
      }
      lastAttemptAt = now;

      try {
        const date = new Date();
        targetsForCurrentDay(date);
        const remoteUsage = await fetchRemoteDailyUsage({ apiUrl: syncApiUrl, syncToken }, date);
        if (cancelled || !isCurrentLocalDay(date)) {
          return;
        }

        markUsageSourcesObserved(allUsageSources);
        setCloudSyncSummary(remoteUsage);
        setTargets((currentTargets) => mergeRemoteTargets(currentTargets, remoteUsage));
      } catch (error) {
        if (!cancelled) {
          console.warn('Failed to auto pull cloud usage', error);
        }
      }
    }

    void autoPullCloudUsage('initial');
    const intervalId = setInterval(() => void autoPullCloudUsage('interval'), AUTO_CLOUD_SYNC_MS);
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'active') {
        void autoPullCloudUsage('active');
      }
    });

    return () => {
      cancelled = true;
      clearInterval(intervalId);
      subscription.remove();
    };
  }, [cloudConfigured, hydrated, syncApiUrl, syncToken]);

  useEffect(() => {
    if (!hydrated || !iCloudSyncEnabled || !iCloudSupported || !canReadNativeUsage(provider.kind, authorization)) {
      return;
    }

    let cancelled = false;
    let lastAttemptAt = 0;

    async function autoSyncICloud(reason: 'initial' | 'interval' | 'active') {
      const now = Date.now();
      if (reason === 'active' && now - lastAttemptAt < AUTO_ICLOUD_ACTIVE_THROTTLE_MS) {
        return;
      }
      lastAttemptAt = now;

      try {
        const date = new Date();
        const localDay = localDateKey(date);
        const currentTargets = targetsForCurrentDay(date);
        const snapshot = await buildICloudDailySnapshot(date, currentTargets);
        const [pushResult, localDeviceId, envelopes] = await Promise.all([
          snapshot.entries.length > 0 ? pushICloudDailySnapshot(localDay, snapshot) : Promise.resolve({ recordName: undefined, modifiedAtMs: undefined }),
          getICloudDeviceId(),
          fetchICloudDailySnapshots(localDay),
        ]);
        if (cancelled || !isCurrentLocalDay(date)) {
          return;
        }

        const result = iCloudMinutesByTarget(envelopes, currentTargets, localDeviceId);
        markUsageSourcesObserved(allUsageSources);
        if (result.pulledSnapshots > 0) {
          setTargets((existingTargets) => mergeICloudTargets(existingTargets, result));
        }
        setICloudSyncSummary({
          status: iCloudSyncSummary?.status ?? 'notChecked',
          pulledSnapshots: result.pulledSnapshots,
          pulledMinutes: result.pulledMinutes,
          pushedRecordName: pushResult.recordName,
          localDay,
        });
      } catch (error) {
        if (!cancelled) {
          console.warn('Failed to auto sync iCloud usage', error);
        }
      }
    }

    void autoSyncICloud('initial');
    const intervalId = setInterval(() => void autoSyncICloud('interval'), AUTO_ICLOUD_SYNC_MS);
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'active') {
        void autoSyncICloud('active');
      }
    });

    return () => {
      cancelled = true;
      clearInterval(intervalId);
      subscription.remove();
    };
  }, [authorization, hydrated, iCloudSupported, iCloudSyncEnabled, provider.kind]);

  async function pullCloudUsage(): Promise<RemoteDailyUsageResponse | null> {
    if (!cloudConfigured) {
      return null;
    }

    const remoteUsage = await fetchRemoteDailyUsage({ apiUrl: syncApiUrl, syncToken }, new Date());
    setCloudSyncSummary(remoteUsage);
    return remoteUsage;
  }

  async function syncUsage() {
    setSyncing(true);
    try {
      const latestAuthorization = await provider.getAuthorizationStatus();
      setAuthorization(latestAuthorization);

      if (!canReadNativeUsage(provider.kind, latestAuthorization)) {
        Alert.alert(
          Platform.OS === 'ios' && latestAuthorization === 'authorizedLimited'
            ? 'Screen Time Permission Is Limited'
            : 'Screen Time Access Needed',
          screenTimeAccessMessage(latestAuthorization),
          [
            { text: 'Cancel', style: 'cancel' },
            { text: 'Open Settings', onPress: () => void provider.openSettings?.() },
          ],
        );
        return;
      }

      const date = new Date();
      targetsForCurrentDay(date);
      const [usage, remoteUsage, detailedUsage] = await Promise.all([
        provider.getDailyUsage(date),
        pullCloudUsage().catch((error) => {
          console.warn('Failed to pull cloud usage', error);
          return null;
        }),
        provider.getDetailedUsage
          ? provider.getDetailedUsage(date).catch((error) => {
              console.warn('Failed to sync detailed hourly usage', error);
              return [];
            })
          : Promise.resolve<ScreenTimeDetailedUsage[]>([]),
      ]);

      if (!isCurrentLocalDay(date)) {
        return;
      }

      markUsageSourcesObserved(
        provider.kind === 'mock' ? ['mobile', 'web'] : Platform.OS === 'ios' ? allUsageSources : ['mobile'],
      );
      if (remoteUsage) {
        markUsageSourcesObserved(allUsageSources);
      }
      setHourlyMinutes(hourlyMinutesFromDetailedUsage(detailedUsage, date, targetsRef.current));
      const localDay = localDateKey(date);
      const dayChanged = activeLocalDayRef.current !== localDay;
      activeLocalDayRef.current = localDay;
      setTargets((currentTargets) => {
        const currentDayTargets = dayChanged ? currentTargets.map(withoutDailyUsage) : currentTargets;
        const withNativeUsage = mergeDeviceUsage(currentDayTargets, usage);
        return remoteUsage ? mergeRemoteTargets(withNativeUsage, remoteUsage) : withNativeUsage;
      });
    } catch (error) {
      Alert.alert('Sync Failed', 'Screen-time data could not be refreshed. Try again in a moment.');
    } finally {
      setSyncing(false);
    }
  }

  async function handleEnableAccess() {
    setSyncing(true);
    try {
      const nextAuthorization = await provider.requestAuthorization();
      setAuthorization(nextAuthorization);

      if (canReadNativeUsage(provider.kind, nextAuthorization)) {
        await syncUsage();
        return;
      }

      Alert.alert(
        Platform.OS === 'ios' && nextAuthorization === 'authorizedLimited'
          ? 'Screen Time Permission Is Limited'
          : 'Finish Permission Setup',
        screenTimeAccessMessage(nextAuthorization),
      );
    } catch (error) {
      Alert.alert('Access Failed', 'Screen-time access could not be requested. Try again from system settings.');
    } finally {
      setSyncing(false);
    }
  }

  function markUsageSourcesObserved(sources: UsageSource[]) {
    setObservedSources((current) => new Set([...current, ...sources]));
  }

  function selectAllUsageSources() {
    setUsageSources(new Set(allUsageSources));
  }

  function toggleUsageSource(source: UsageSource) {
    setUsageSources((current) => {
      const allSelected = allUsageSources.every((candidate) => current.has(candidate));
      if (allSelected) {
        return new Set([source]);
      }

      const next = new Set(current);
      if (next.has(source)) {
        if (next.size === 1) {
          return new Set(allUsageSources);
        }
        next.delete(source);
      } else {
        next.add(source);
      }
      return next;
    });
  }

  function toggleTarget(targetId: string, enabled: boolean) {
    setTargets((currentTargets) =>
      currentTargets.map((target) => (target.id === targetId ? { ...target, enabled } : target)),
    );
  }

  async function handleImportBrowserHistory() {
    setImportingHistory(true);
    try {
      const date = new Date();
      targetsForCurrentDay(date);
      const picked = await importBrowserHistoryFile(date);
      if (picked.canceled || !isCurrentLocalDay(date)) {
        return;
      }

      markUsageSourcesObserved(['web']);
      setHistoryImportSummary(picked.result.summary);
      setTargets((currentTargets) => mergeBrowserHistory(currentTargets, picked.result.estimates));

      Alert.alert(
        'Browser History Imported',
        `${picked.result.summary.matchedVisits} visits across ${picked.result.estimates.length} websites were imported for ${picked.result.summary.selectedDayLabel}.`,
      );
    } catch (error) {
      Alert.alert('Import Failed', 'Choose a CSV, JSON, HTML, or text export that contains browser history URLs.');
    } finally {
      setImportingHistory(false);
    }
  }

  async function handleCreateSyncToken() {
    if (!syncApiUrl.trim()) {
      Alert.alert('Worker URL Needed', 'Enter your deployed Cloudflare Worker URL first.');
      return;
    }

    setCloudSyncing(true);
    try {
      const account = await createSyncToken(syncApiUrl);
      setSyncToken(account.syncToken);
      Alert.alert('Sync Token Created', 'Paste this token into the Mac tracker and Chrome extension settings. It is stored only on your devices.');
    } catch (error) {
      Alert.alert('Cloud Sync Failed', error instanceof Error ? error.message : 'Could not create a sync token.');
    } finally {
      setCloudSyncing(false);
    }
  }

  async function handlePullCloudUsage() {
    if (!cloudConfigured) {
      Alert.alert('Cloud Sync Not Configured', 'Enter your Worker URL and sync token first.');
      return;
    }

    setCloudSyncing(true);
    try {
      const date = new Date();
      targetsForCurrentDay(date);
      const remoteUsage = await fetchRemoteDailyUsage({ apiUrl: syncApiUrl, syncToken }, date);
      if (!isCurrentLocalDay(date)) {
        return;
      }
      markUsageSourcesObserved(allUsageSources);
      setCloudSyncSummary(remoteUsage);
      setTargets((currentTargets) => mergeRemoteTargets(currentTargets, remoteUsage));
      const syncedMinutes = remoteMinutes(remoteUsage.totals.reduce((total, entry) => total + entry.durationMs, 0));
      Alert.alert('Cloud Usage Synced', `${formatDuration(syncedMinutes)} imported from Mac and Chrome for today.`);
    } catch (error) {
      Alert.alert('Cloud Sync Failed', error instanceof Error ? error.message : 'Could not pull cloud usage.');
    } finally {
      setCloudSyncing(false);
    }
  }

  async function handleCheckICloudStatus() {
    setICloudSyncing(true);
    try {
      const status = await getICloudAccountStatus();
      setICloudSyncSummary({
        status,
        pulledSnapshots: iCloudSyncSummary?.pulledSnapshots ?? 0,
        pulledMinutes: iCloudSyncSummary?.pulledMinutes ?? 0,
        pushedRecordName: iCloudSyncSummary?.pushedRecordName,
        localDay: localDateKey(new Date()),
      });
      Alert.alert('iCloud Status', iCloudStatusLabel(status));
    } catch (error) {
      Alert.alert('iCloud Sync Failed', error instanceof Error ? error.message : 'Could not check iCloud status.');
    } finally {
      setICloudSyncing(false);
    }
  }

  async function handlePushICloudSnapshot() {
    if (!iCloudSupported) {
      Alert.alert('iCloud Sync Unavailable', 'Create an iOS development or production build with the time.md CloudKit container enabled.');
      return;
    }

    setICloudSyncing(true);
    try {
      const date = new Date();
      const snapshot = await buildICloudDailySnapshot(date, targetsForCurrentDay(date));
      const result = await pushICloudDailySnapshot(snapshot.localDay, snapshot);
      if (!isCurrentLocalDay(date)) {
        return;
      }
      setICloudSyncSummary({
        status: iCloudSyncSummary?.status ?? 'notChecked',
        pulledSnapshots: iCloudSyncSummary?.pulledSnapshots ?? 0,
        pulledMinutes: iCloudSyncSummary?.pulledMinutes ?? 0,
        pushedRecordName: result.recordName,
        localDay: snapshot.localDay,
      });
      Alert.alert('iCloud Snapshot Pushed', `${snapshot.entries.length} local usage totals were saved to your private iCloud database.`);
    } catch (error) {
      Alert.alert('iCloud Sync Failed', error instanceof Error ? error.message : 'Could not push today’s usage to iCloud.');
    } finally {
      setICloudSyncing(false);
    }
  }

  async function handlePullICloudSnapshots() {
    if (!iCloudSupported) {
      Alert.alert('iCloud Sync Unavailable', 'Create an iOS development or production build with the time.md CloudKit container enabled.');
      return;
    }

    setICloudSyncing(true);
    try {
      const date = new Date();
      const localDay = localDateKey(date);
      const currentTargets = targetsForCurrentDay(date);
      const [localDeviceId, envelopes] = await Promise.all([
        getICloudDeviceId(),
        fetchICloudDailySnapshots(localDay),
      ]);
      if (!isCurrentLocalDay(date)) {
        return;
      }
      const result = iCloudMinutesByTarget(envelopes, currentTargets, localDeviceId);
      markUsageSourcesObserved(allUsageSources);
      setTargets((currentTargets) => mergeICloudTargets(currentTargets, result));
      setICloudSyncSummary({
        status: iCloudSyncSummary?.status ?? 'notChecked',
        pulledSnapshots: result.pulledSnapshots,
        pulledMinutes: result.pulledMinutes,
        pushedRecordName: iCloudSyncSummary?.pushedRecordName,
        localDay,
      });
      Alert.alert('iCloud Usage Pulled', `${formatDuration(result.pulledMinutes)} imported from ${result.pulledSnapshots} remote time.md snapshot${result.pulledSnapshots === 1 ? '' : 's'}.`);
    } catch (error) {
      Alert.alert('iCloud Sync Failed', error instanceof Error ? error.message : 'Could not pull iCloud usage.');
    } finally {
      setICloudSyncing(false);
    }
  }

  async function handleExportScreenTimeData() {
    setExportingScreenTime(true);
    try {
      const exportDate = new Date();
      const generatedAt = new Date();
      const latestAuthorization = await provider.getAuthorizationStatus().catch(() => authorization);
      setAuthorization(latestAuthorization);

      let detailedUsage: ScreenTimeDetailedUsage[] = [];
      if (provider.getDetailedUsage && canReadNativeUsage(provider.kind, latestAuthorization)) {
        try {
          detailedUsage = await provider.getDetailedUsage(exportDate);
        } catch (error) {
          console.warn('Failed to read detailed screen-time rows for export', error);
        }
      }

      const payload = buildScreenTimeExportPayload({
        authorization: latestAuthorization,
        cloudSyncSummary,
        currency,
        date: exportDate,
        detailedUsage,
        digestLabel: digest.label,
        generatedAt,
        historyImportSummary,
        hourlyValue: rate,
        limitMinutes,
        providerKind: provider.kind,
        targets,
      });
      const directory = FileSystem.documentDirectory;
      if (!directory) {
        throw new Error('This build cannot write an export file.');
      }

      const fileName = exportFileName(exportDate, generatedAt);
      const fileUri = `${directory}${fileName}`;
      await FileSystem.writeAsStringAsync(fileUri, JSON.stringify(payload, null, 2), {
        encoding: FileSystem.EncodingType.UTF8,
      });

      setScreenTimeExportSummary({
        fileName,
        detailedRows: detailedUsage.length,
        targetCount: targets.length,
        exportedAtLabel: generatedAt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
      });

      await Share.share(
        {
          title: 'time.md Screen Time Export',
          url: fileUri,
          message: `time.md Screen Time export for ${localDateKey(exportDate)} (${detailedUsage.length} detailed rows).`,
        },
        {
          subject: 'time.md Screen Time Export',
        },
      );

      if (provider.kind === 'native' && latestAuthorization !== 'authorized') {
        Alert.alert('Export Created Without Raw iOS Rows', screenTimeAccessMessage(latestAuthorization));
      } else if (detailedUsage.length === 0) {
        Alert.alert('Export Created', 'The JSON file includes app and website totals, but no raw usage rows were available for the selected day.');
      }
    } catch (error) {
      Alert.alert('Export Failed', error instanceof Error ? error.message : 'Could not write the Screen Time export file.');
    } finally {
      setExportingScreenTime(false);
    }
  }

  async function handleScheduleDigest() {
    if (provider.kind === 'native' && provider.scheduleDailyDigest) {
      const notificationsGranted = await ensureNotificationPermissions();
      if (!notificationsGranted) {
        Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily time.md digest.');
        return;
      }

      const scheduled = await provider.scheduleDailyDigest({
        hour: digest.hour,
        minute: digest.minute,
        hourlyValue: rate,
        currencySymbol: currencySymbols[currency],
        targets,
      });

      if (scheduled) {
        setDigestTime(digest.label);
        Alert.alert('Digest Scheduled', `time.md will calculate live device usage every day at ${digest.label}.`);
        return;
      }
    }

    const notificationId = await scheduleDailyDigest({
      cost: totalCost,
      currency,
      minutes: totalMinutes,
      hour: digest.hour,
      minute: digest.minute,
    });

    if (!notificationId) {
      Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily time.md digest.');
      return;
    }

    setDigestTime(digest.label);
    Alert.alert('Digest Scheduled', `time.md will send your attention-cost digest every day at ${digest.label}.`);
  }

  async function handleSendPreview() {
    const sent = await sendTestDigest(totalCost, currency, totalMinutes);
    Alert.alert(sent ? 'Preview Sent' : 'Notifications Disabled', sent ? 'Check your notification shade.' : 'Enable notifications to send a preview.');
  }

  return (
    <SafeAreaView style={styles.safeArea}>
      <StatusBar barStyle="dark-content" />
      <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={styles.keyboardView}>
        <ScrollView
          key={activeTab}
          contentContainerStyle={styles.content}
          keyboardShouldPersistTaps="handled"
          showsVerticalScrollIndicator={false}
          style={styles.scrollView}
        >
          <View style={styles.header}>
            <View style={styles.brandRow}>
              <Image source={require('./assets/icon.png')} style={styles.brandMark} accessibilityLabel="time.md app icon" />
              <View style={styles.brandCopy}>
                <Text style={styles.appName}>time.md</Text>
                <Text style={styles.appSubtitle}>Your time, accounted for.</Text>
              </View>
            </View>
            <Button
              onPress={needsNativeAccess ? handleEnableAccess : syncUsage}
              variant={needsNativeAccess ? 'primary' : 'secondary'}
              disabled={syncing}
              style={styles.syncButton}
            >
              {syncing ? 'Syncing…' : needsNativeAccess ? accessButtonLabel : 'Sync Screen Time'}
            </Button>
          </View>

          {activeTab === 'overview' ? (
            <>
          <DashboardFilters
            range={usageRange}
            selectedSources={usageSources}
            onRangeChange={setUsageRange}
            onSelectAllSources={selectAllUsageSources}
            onToggleSource={toggleUsageSource}
          />

          <Card style={styles.heroCard}>
            <View style={styles.heroTopRow}>
              <View style={styles.heroCopy}>
                <Text style={styles.eyebrow}>{filteredUsage.periodLabel} · {filteredUsage.sourceLabel}</Text>
                <Text style={styles.heroAmount}>{formatCurrency(filteredTotalCost, currency)}</Text>
                <Text style={styles.heroDescription}>
                  {formatDuration(filteredTotalMinutes)} across {activeTargetCount} {revealsObservedWebsites ? 'observed' : 'included'} apps and websites at {currencySymbols[currency]}
                  {rate.toLocaleString()}/hour
                </Text>
              </View>
              <View style={styles.statusBadge}>
                <View
                  style={[
                    styles.statusDot,
                    authorization === 'authorized' ? styles.statusDotOn : authorization === 'denied' ? styles.statusDotDanger : styles.statusDotMuted,
                  ]}
                />
                <Text style={styles.statusBadgeText}>{statusLabel}</Text>
              </View>
            </View>

            {usageRange === 'day' ? (
              <View style={styles.progressBlock}>
                <View style={styles.progressLabels}>
                  <Text style={styles.progressLabel}>Daily Budget</Text>
                  <Text style={[styles.progressValue, overLimit ? styles.dangerText : null]}>
                    {limitMinutes > 0
                      ? overLimit
                        ? `${formatDuration(filteredTotalMinutes - limitMinutes)} over`
                        : `${formatDuration(limitMinutes - filteredTotalMinutes)} left`
                      : 'No limit set'}
                  </Text>
                </View>
                <View style={styles.progressTrack}>
                  <View style={[styles.progressFill, { width: `${progress * 100}%` }, overLimit ? styles.progressFillDanger : null]} />
                </View>
              </View>
            ) : (
              <View style={styles.progressBlock}>
                <View style={styles.progressLabels}>
                  <Text style={styles.progressLabel}>Data Coverage</Text>
                  <Text style={styles.progressValue}>{filteredUsage.coveredDays} of {filteredUsage.expectedDays} days</Text>
                </View>
                <View style={styles.progressTrack}>
                  <View
                    style={[
                      styles.progressFill,
                      styles.progressFillCoverage,
                      { width: `${(filteredUsage.coveredDays / filteredUsage.expectedDays) * 100}%` },
                    ]}
                  />
                </View>
              </View>
            )}

            <View style={styles.statGrid}>
              {usageRange === 'day' ? (
                <Stat label="Projected Today" value={formatCurrency(projectionCost, currency)} detail={formatDuration(projectionMinutes)} />
              ) : (
                <Stat label="Daily Average" value={formatCurrency(calculateCost(filteredUsage.averageDailyMinutes, rate), currency)} detail={formatDuration(filteredUsage.averageDailyMinutes)} />
              )}
              <Stat
                label={usageRange === 'day' ? 'Notification' : 'Range'}
                value={usageRange === 'day' ? digest.label : `${filteredUsage.coveredDays}/${filteredUsage.expectedDays}`}
                detail={usageRange === 'day' ? 'Daily digest' : `${filteredUsage.rangeStartLabel}–${filteredUsage.rangeEndLabel}`}
              />
              <Stat label="Tracked" value={`${activeTargetCount}`} detail="Apps + sites" />
            </View>

            <View style={styles.quoteBox}>
              <Text style={styles.quoteText}>See where your time went, then decide what deserves the next hour.</Text>
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Visual Overview"
              title={`${filteredUsage.periodLabel} at a Glance`}
              description={`${filteredUsage.sourceLabel} across the selected range. Historical views fill in as each day is synced on this device.`}
            />
            <UsageVisualizations
              currency={currency}
              hourlyMinutes={filteredUsage.hourlyMinutes}
              hourlyValue={rate}
              periodLabel={filteredUsage.periodLabel}
              points={filteredUsage.trendPoints}
              targets={filteredUsage.targets}
              totalMinutes={filteredTotalMinutes}
              usesHourlyTrend={filteredUsage.usesHourlyTrend}
            />
          </Card>
            </>
          ) : null}

          {activeTab === 'activity' ? (
            <>
              <DashboardFilters
                range={usageRange}
                selectedSources={usageSources}
                onRangeChange={setUsageRange}
                onSelectAllSources={selectAllUsageSources}
                onToggleSource={toggleUsageSource}
              />

          <Card>
            <SectionHeader
              eyebrow="Applications"
              title="App Usage"
              description={`${filteredUsage.periodLabel} · ${filteredUsage.sourceLabel}. Toggle an app to include or exclude it from dashboard totals and the daily digest.`}
            />
            <View style={styles.targetList}>
              {apps.length === 0 ? (
                <Text style={styles.historyImportText}>No app activity matches the selected range and sources.</Text>
              ) : null}
              {apps.map((target) => (
                <TargetRow
                  key={target.id}
                  currency={currency}
                  hourlyValue={rate}
                  maxMinutes={maxTargetMinutes}
                  onToggle={(enabled) => toggleTarget(target.id, enabled)}
                  target={target}
                />
              ))}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Websites"
              title="Website Activity"
              description={`${filteredUsage.periodLabel} · ${filteredUsage.sourceLabel}. Browser-app duration drives the Web total. Detected domains appear as a breakdown and are only counted as a fallback when no browser duration is available.`}
            />
            <View style={styles.targetList}>
              {websites.length === 0 ? (
                <Text style={styles.historyImportText}>No website activity matches the selected range and sources.</Text>
              ) : null}
              {websites.map((target) => (
                <TargetRow
                  key={target.id}
                  currency={currency}
                  hourlyValue={rate}
                  maxMinutes={maxTargetMinutes}
                  onToggle={(enabled) => toggleTarget(target.id, enabled)}
                  target={target}
                />
              ))}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Browser History"
              title="Import Website Activity"
              description="Bring in Chrome, Safari, or Takeout history exports to discover and estimate time across every visited domain."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Mobile operating systems do not allow silent browser-history reads. Import a CSV, JSON, HTML, or text export and time.md will aggregate every domain for today.
              </Text>
              <Button onPress={handleImportBrowserHistory} disabled={importingHistory} style={styles.historyImportButton}>
                {importingHistory ? 'Importing…' : 'Import Browser History'}
              </Button>
            </View>
            {historyImportSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="Imported Visits" value={`${historyImportSummary.matchedVisits}`} detail={`${historyImportSummary.selectedDayLabel}`} />
                <Stat label="Estimated Time" value={formatDuration(historyImportSummary.estimatedMinutes)} detail="From history" />
                <Stat label="Source" value={historyImportSummary.source.toUpperCase()} detail={historyImportSummary.fileName} />
              </View>
            ) : null}
          </Card>
            </>
          ) : null}

          {activeTab === 'data' ? (
            <>
          <Card>
            <SectionHeader
              eyebrow="iCloud Sync"
              title="Usage Across Devices"
              description="Optional encrypted sync through your private iCloud account. No time.md server or account is required."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Push today’s local device totals to CloudKit, then pull snapshots from your other time.md devices. Per-app details are stored in CloudKit encrypted fields.
              </Text>
              <View style={styles.syncPreferenceRow}>
                <View style={styles.syncPreferenceCopy}>
                  <Text style={styles.syncPreferenceTitle}>Automatic iCloud Sync</Text>
                  <Text style={styles.historyImportText}>When enabled, refresh local usage and exchange today’s snapshot while time.md is running.</Text>
                </View>
                <Toggle value={iCloudSyncEnabled} onValueChange={setICloudSyncEnabled} />
              </View>
            </View>
            <View style={styles.actionRow}>
              <Button onPress={handleCheckICloudStatus} disabled={iCloudSyncing} style={styles.actionButton}>
                Check iCloud
              </Button>
              <Button onPress={handlePushICloudSnapshot} disabled={iCloudSyncing || !iCloudSupported} variant="secondary" style={styles.actionButton}>
                {iCloudSyncing ? 'Syncing…' : 'Push Today'}
              </Button>
              <Button onPress={handlePullICloudSnapshots} disabled={iCloudSyncing || !iCloudSupported} variant="secondary" style={styles.actionButton}>
                Pull iCloud
              </Button>
            </View>
            {iCloudSyncSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="iCloud" value={iCloudStatusLabel(iCloudSyncSummary.status).replace(/\.$/, '')} detail={iCloudSyncSummary.localDay} />
                <Stat label="Pulled Time" value={formatDuration(iCloudSyncSummary.pulledMinutes)} detail={`${iCloudSyncSummary.pulledSnapshots} snapshot${iCloudSyncSummary.pulledSnapshots === 1 ? '' : 's'}`} />
                <Stat label="Last Push" value={iCloudSyncSummary.pushedRecordName ? 'Saved' : '—'} detail={iCloudSyncSummary.pushedRecordName ?? 'No local push yet'} />
              </View>
            ) : !iCloudSupported ? (
              <View style={styles.historyImportBox}>
                <Text style={styles.historyImportText}>iCloud sync requires an iOS development or production build with the shared time.md CloudKit container. Expo Go uses local-only mode.</Text>
              </View>
            ) : null}
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Export"
              title="Detailed Screen Time Data"
              description="Share a JSON export with today’s app and website totals, source breakdowns, cloud/history summaries, and raw platform usage rows when available."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Exports stay on-device until you share them. The file excludes sync tokens and includes raw hourly DeviceActivity rows only when iOS Screen Time data access is authorized.
              </Text>
              <Button onPress={handleExportScreenTimeData} disabled={exportingScreenTime} style={styles.historyImportButton}>
                {exportingScreenTime ? 'Exporting…' : 'Export Screen Time JSON'}
              </Button>
            </View>
            {screenTimeExportSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="Rows" value={`${screenTimeExportSummary.detailedRows}`} detail="Detailed data" />
                <Stat label="Targets" value={`${screenTimeExportSummary.targetCount}`} detail="Exported totals" />
                <Stat label="File" value={screenTimeExportSummary.exportedAtLabel} detail={screenTimeExportSummary.fileName} />
              </View>
            ) : null}
          </Card>
            </>
          ) : null}

          {activeTab === 'settings' ? (
            <>
          <Card>
            <SectionHeader
              eyebrow="Settings"
              title="Cost Formula"
              description="time.md multiplies tracked minutes by the hourly value you choose."
            />

            <View style={styles.settingsGroup}>
              <Text style={styles.fieldLabel}>Currency</Text>
              <View style={styles.currencyRow}>
                {currencies.map((item) => {
                  const selected = item === currency;
                  return (
                    <Pressable
                      key={item}
                      accessibilityRole="button"
                      onPress={() => setCurrency(item)}
                      style={[styles.currencyChip, selected ? styles.currencyChipSelected : null]}
                    >
                      <Text style={[styles.currencyChipText, selected ? styles.currencyChipTextSelected : null]}>
                        {currencySymbols[item]} {item}
                      </Text>
                    </Pressable>
                  );
                })}
              </View>
            </View>

            <View style={styles.inputGrid}>
              <Field
                label="Hourly Value"
                onChangeText={setHourlyValue}
                prefix={currencySymbols[currency]}
                value={hourlyValue}
              />
              <Field label="Daily Budget" onChangeText={setDailyLimitHours} suffix="hours" value={dailyLimitHours} />
              <Field label="Digest Time" onChangeText={setDigestTime} placeholder="21:30" value={digestTime} />
            </View>

            <View style={styles.actionRow}>
              <Button onPress={handleScheduleDigest} style={styles.actionButton}>
                Schedule Digest
              </Button>
              <Button onPress={handleSendPreview} variant="secondary" style={styles.actionButton}>
                Send Preview
              </Button>
            </View>
          </Card>

          <Card style={styles.connectorCard}>
            <SectionHeader
              eyebrow="Native Connector"
              title="Ready for Real Screen Time"
              description="This build includes a discovery-first native provider. Expo Go uses demo data; development and production builds enumerate real app and website activity."
            />
            <View style={styles.connectorRows}>
              <ConnectorRow platform="iOS" detail="FamilyControls authorization and current-device app/domain discovery on iOS 26.4+ with Screen Time data access" />
              <ConnectorRow platform="Android" detail="UsageStatsManager event reads plus a native alarm receiver for live daily digests" />
              <ConnectorRow platform="iCloud" detail="Optional CloudKit sync exchanges encrypted daily snapshots with the direct-distributed time.md Mac app" />
              <ConnectorRow platform="Websites" detail="iOS DeviceActivity can return web-domain activity; Android and older iOS builds can use explicit browser-history import or Chrome extension sync" />
            </View>
          </Card>
            </>
          ) : null}

          {!hydrated ? (
            <View style={styles.loadingOverlay}>
              <ActivityIndicator color={colors.gray1000} />
              <Text style={styles.loadingText}>Loading settings…</Text>
            </View>
          ) : null}
        </ScrollView>
        <BottomTabBar activeTab={activeTab} onTabChange={setActiveTab} />
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

type StatProps = {
  label: string;
  value: string;
  detail: string;
};

function Stat({ label, value, detail }: StatProps) {
  return (
    <View style={styles.statCard}>
      <Text style={styles.statLabel}>{label}</Text>
      <Text style={styles.statValue}>{value}</Text>
      <Text style={styles.statDetail}>{detail}</Text>
    </View>
  );
}

type FieldProps = {
  label: string;
  value: string;
  onChangeText: (value: string) => void;
  prefix?: string;
  suffix?: string;
  placeholder?: string;
  keyboardType?: 'decimal-pad' | 'default' | 'url';
  autoCapitalize?: 'none' | 'sentences' | 'words' | 'characters';
};

function Field({ label, value, onChangeText, prefix, suffix, placeholder, keyboardType = 'decimal-pad', autoCapitalize }: FieldProps) {
  return (
    <View style={styles.field}>
      <Text style={styles.fieldLabel}>{label}</Text>
      <View style={styles.inputWrapper}>
        {prefix ? <Text style={styles.inputAffix}>{prefix}</Text> : null}
        <TextInput
          autoCapitalize={autoCapitalize}
          keyboardType={keyboardType}
          onChangeText={onChangeText}
          placeholder={placeholder}
          placeholderTextColor={colors.gray700}
          style={styles.input}
          value={value}
        />
        {suffix ? <Text style={styles.inputAffix}>{suffix}</Text> : null}
      </View>
    </View>
  );
}

type TargetRowProps = {
  target: TrackedTarget;
  hourlyValue: number;
  currency: CurrencyCode;
  maxMinutes: number;
  onToggle: (enabled: boolean) => void;
};

function TargetRow({ target, hourlyValue, currency, maxMinutes, onToggle }: TargetRowProps) {
  const includedInView = target.includedInFilteredTotal ?? target.enabled;
  const cost = calculateCost(includedInView ? target.minutes : 0, hourlyValue);
  const width = `${Math.max(5, (target.minutes / maxMinutes) * 100)}%` as `${number}%`;
  const sourceMinutes = sourceMinutesForTarget(target);
  const sourceBadges = allUsageSources
    .filter((source) => sourceMinutes[source] > 0)
    .map((source) => `${formatDuration(sourceMinutes[source])} ${source === 'mac' ? 'Mac' : source === 'web' ? 'Web' : 'Mobile'}`);
  const sourceDetail = sourceBadges.length > 0 ? `${target.subtitle} · ${sourceBadges.join(' · ')}` : target.subtitle;
  const inclusionDetail = includedInView && !target.enabled
    ? `${sourceDetail} · observed here, excluded from All Sources`
    : sourceDetail;

  return (
    <View style={[styles.targetRow, !includedInView ? styles.targetRowDisabled : null]}>
      <View style={[styles.targetIcon, { backgroundColor: includedInView ? target.accent : colors.gray300 }]}>
        <Text style={styles.targetIconText}>{target.icon}</Text>
      </View>
      <View style={styles.targetMiddle}>
        <View style={styles.targetNameRow}>
          <Text style={styles.targetName}>{target.name}</Text>
          <Text style={styles.targetDuration}>{formatDuration(target.minutes)}</Text>
        </View>
        <Text style={styles.targetSubtitle}>{inclusionDetail}</Text>
        <View style={styles.targetBarTrack}>
          <View style={[styles.targetBarFill, { width, backgroundColor: target.accent, opacity: includedInView ? 1 : 0.35 }]} />
        </View>
      </View>
      <View style={styles.targetRight}>
        <Text style={styles.targetCost}>{formatCurrency(cost, currency)}</Text>
        <Toggle value={target.enabled} onValueChange={onToggle} />
      </View>
    </View>
  );
}

type ConnectorRowProps = {
  platform: string;
  detail: string;
};

function ConnectorRow({ platform, detail }: ConnectorRowProps) {
  return (
    <View style={styles.connectorRow}>
      <Text style={styles.connectorPlatform}>{platform}</Text>
      <Text style={styles.connectorDetail}>{detail}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  safeArea: {
    flex: 1,
    backgroundColor: colors.background200,
  },
  keyboardView: {
    flex: 1,
  },
  scrollView: {
    flex: 1,
    backgroundColor: colors.background200,
  },
  content: {
    padding: spacing[4],
    paddingBottom: spacing[10],
    gap: spacing[4],
  },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing[3],
    paddingTop: spacing[2],
  },
  brandRow: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[3],
  },
  brandMark: {
    width: 44,
    height: 44,
    borderRadius: radius.md,
  },
  brandCopy: {
    flex: 1,
  },
  appName: {
    ...typography.heading20,
    color: colors.primary,
  },
  appSubtitle: {
    ...typography.copy13,
    color: colors.secondary,
  },
  syncButton: {
    paddingHorizontal: spacing[3],
  },
  heroCard: {
    gap: spacing[6],
  },
  heroTopRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'flex-start',
    gap: spacing[4],
  },
  heroCopy: {
    flex: 1,
    gap: spacing[1],
  },
  eyebrow: {
    ...typography.label12,
    color: colors.blue700,
    fontWeight: '600',
    letterSpacing: 0.6,
    textTransform: 'uppercase',
  },
  heroAmount: {
    fontSize: 56,
    lineHeight: 64,
    fontWeight: '600',
    letterSpacing: -2.8,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  heroDescription: {
    ...typography.copy14,
    color: colors.secondary,
  },
  statusBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[2],
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.full,
    paddingHorizontal: spacing[3],
    paddingVertical: spacing[2],
    backgroundColor: colors.background100,
  },
  statusDot: {
    width: 8,
    height: 8,
    borderRadius: radius.full,
  },
  statusDotOn: {
    backgroundColor: colors.green700,
  },
  statusDotMuted: {
    backgroundColor: colors.amber700,
  },
  statusDotDanger: {
    backgroundColor: colors.red700,
  },
  statusBadgeText: {
    ...typography.label12,
    color: colors.primary,
    fontWeight: '600',
  },
  progressBlock: {
    gap: spacing[2],
  },
  progressLabels: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  progressLabel: {
    ...typography.label13,
    color: colors.secondary,
  },
  progressValue: {
    ...typography.label13,
    color: colors.primary,
    fontWeight: '600',
  },
  dangerText: {
    color: colors.red700,
  },
  progressTrack: {
    height: 10,
    borderRadius: radius.full,
    backgroundColor: colors.gray100,
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
    borderRadius: radius.full,
    backgroundColor: colors.gray1000,
  },
  progressFillDanger: {
    backgroundColor: colors.red700,
  },
  progressFillCoverage: {
    backgroundColor: colors.blue700,
  },
  statGrid: {
    flexDirection: 'row',
    gap: spacing[3],
  },
  statCard: {
    flex: 1,
    borderRadius: radius.sm,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    backgroundColor: colors.background200,
    padding: spacing[3],
    gap: spacing[1],
  },
  statLabel: {
    ...typography.label12,
    color: colors.secondary,
  },
  statValue: {
    ...typography.heading16,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  statDetail: {
    ...typography.label12,
    color: colors.gray800,
  },
  quoteBox: {
    borderRadius: radius.sm,
    backgroundColor: colors.blue100,
    padding: spacing[4],
  },
  quoteText: {
    ...typography.copy14,
    color: colors.primary,
  },
  historyImportBox: {
    marginTop: spacing[4],
    gap: spacing[3],
    borderRadius: radius.sm,
    backgroundColor: colors.gray100,
    padding: spacing[4],
  },
  historyImportText: {
    ...typography.copy13,
    color: colors.secondary,
  },
  syncPreferenceRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[4],
  },
  syncPreferenceCopy: {
    flex: 1,
    gap: spacing[1],
  },
  syncPreferenceTitle: {
    ...typography.heading14,
    color: colors.primary,
  },
  historyImportButton: {
    alignSelf: 'stretch',
  },
  historySummaryGrid: {
    flexDirection: 'row',
    gap: spacing[3],
    marginTop: spacing[4],
  },
  targetList: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  targetRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[3],
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    padding: spacing[3],
    backgroundColor: colors.background100,
  },
  targetRowDisabled: {
    opacity: 0.62,
  },
  targetIcon: {
    width: 42,
    height: 42,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: radius.sm,
  },
  targetIconText: {
    ...typography.heading16,
    color: colors.background100,
  },
  targetMiddle: {
    flex: 1,
    gap: spacing[1],
  },
  targetNameRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing[2],
  },
  targetName: {
    ...typography.heading14,
    color: colors.primary,
  },
  targetDuration: {
    ...typography.label12,
    color: colors.secondary,
    fontVariant: ['tabular-nums'],
  },
  targetSubtitle: {
    ...typography.copy13,
    color: colors.secondary,
  },
  targetBarTrack: {
    height: 6,
    borderRadius: radius.full,
    overflow: 'hidden',
    backgroundColor: colors.gray100,
  },
  targetBarFill: {
    height: '100%',
    borderRadius: radius.full,
  },
  targetRight: {
    width: 72,
    alignItems: 'flex-end',
    gap: spacing[2],
  },
  targetCost: {
    ...typography.heading14,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  settingsGroup: {
    marginTop: spacing[4],
    gap: spacing[2],
  },
  fieldLabel: {
    ...typography.label13,
    color: colors.primary,
    fontWeight: '600',
  },
  currencyRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing[2],
  },
  currencyChip: {
    minHeight: 36,
    justifyContent: 'center',
    borderRadius: radius.full,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[3],
  },
  currencyChipSelected: {
    backgroundColor: colors.gray1000,
    borderColor: colors.gray1000,
  },
  currencyChipText: {
    ...typography.button14,
    color: colors.primary,
  },
  currencyChipTextSelected: {
    color: colors.background100,
  },
  inputGrid: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  field: {
    gap: spacing[2],
  },
  inputWrapper: {
    minHeight: 48,
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
    borderColor: colors.grayAlpha400,
    borderRadius: radius.sm,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[3],
  },
  inputAffix: {
    ...typography.label14,
    color: colors.secondary,
  },
  input: {
    flex: 1,
    minHeight: 48,
    ...typography.label16,
    color: colors.primary,
    paddingHorizontal: spacing[2],
    fontVariant: ['tabular-nums'],
  },
  actionRow: {
    flexDirection: 'row',
    gap: spacing[3],
    marginTop: spacing[4],
  },
  actionButton: {
    flex: 1,
  },
  connectorCard: {
    backgroundColor: colors.background100,
  },
  connectorRows: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  connectorRow: {
    borderLeftWidth: 2,
    borderLeftColor: colors.gray1000,
    paddingLeft: spacing[3],
    gap: spacing[1],
  },
  connectorPlatform: {
    ...typography.heading14,
    color: colors.primary,
  },
  connectorDetail: {
    ...typography.copy13,
    color: colors.secondary,
  },
  loadingOverlay: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacing[2],
    paddingVertical: spacing[4],
  },
  loadingText: {
    ...typography.label14,
    color: colors.secondary,
  },
});
