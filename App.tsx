import AsyncStorage from '@react-native-async-storage/async-storage';
import * as FileSystem from 'expo-file-system';
import { useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  AppState,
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
import { Button } from './src/components/Button';
import { Card } from './src/components/Card';
import { SectionHeader } from './src/components/SectionHeader';
import { Toggle } from './src/components/Toggle';
import { defaultTargets } from './src/data/trackedTargets';
import {
  buildWeeklySeries,
  calculateCost,
  currencySymbols,
  dailyProjection,
  formatCurrency,
  formatDuration,
  sumMinutes,
} from './src/domain/cost';
import { importBrowserHistoryFile, type BrowserHistoryImportSummary } from './src/services/browserHistory';
import { ensureNotificationPermissions, scheduleDailyDigest, sendTestDigest } from './src/services/notifications';
import { getScreenTimeProvider, type ScreenTimeAuthorization, type ScreenTimeDetailedUsage } from './src/services/screenTime';
import {
  createSyncToken,
  fetchRemoteDailyUsage,
  hasSyncConfig,
  localDateKey,
  remoteMinutes,
  type RemoteDailyUsageResponse,
  type RemoteDailyUsageTotal,
} from './src/services/sync';
import { colors, radius, spacing, typography } from './src/theme/geist';
import type { CurrencyCode, TrackedTarget } from './src/types';

const SETTINGS_KEY = 'scrollcost.settings.v1';
const AUTO_CLOUD_SYNC_MS = 2 * 60 * 1000;
const AUTO_CLOUD_ACTIVE_THROTTLE_MS = 30 * 1000;
const currencies: CurrencyCode[] = ['INR', 'USD', 'EUR', 'GBP'];

type PersistedTarget = Pick<TrackedTarget, 'id' | 'enabled' | 'minutes'> & Partial<TrackedTarget>;

type PersistedSettings = {
  hourlyValue: string;
  currency: CurrencyCode;
  dailyLimitHours: string;
  digestTime: string;
  syncApiUrl?: string;
  syncToken?: string;
  targets: PersistedTarget[];
};

type ScreenTimeExportSummary = {
  fileName: string;
  detailedRows: number;
  targetCount: number;
  exportedAtLabel: string;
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
  return `scrollcost-screentime-${localDateKey(date)}-${timestamp}.json`;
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
    schema: 'tech.isolated.scrollcost.screen-time-export.v1',
    app: 'ScrollCost',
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

function mergePersistedTargets(overrides: PersistedSettings['targets'] | undefined): TrackedTarget[] {
  if (!overrides) {
    return defaultTargets;
  }

  const byId = new Map(overrides.map((target) => [target.id, target]));
  const mergedDefaults = defaultTargets.map((target) => {
    const override = byId.get(target.id);
    if (!override) {
      return target;
    }

    return applyPersistedTarget(target, override);
  });
  const defaultIds = new Set(defaultTargets.map((target) => target.id));
  const remoteOnlyTargets = overrides
    .filter((target) => !defaultIds.has(target.id) && typeof target.name === 'string' && typeof target.subtitle === 'string')
    .map((target) => normalizePersistedRemoteTarget(target));

  return [...mergedDefaults, ...remoteOnlyTargets];
}

function applyPersistedTarget(target: TrackedTarget, override: PersistedTarget): TrackedTarget {
  return {
    ...target,
    enabled: typeof override.enabled === 'boolean' ? override.enabled : target.enabled,
    minutes: typeof override.minutes === 'number' ? override.minutes : target.minutes,
    deviceMinutes: typeof override.deviceMinutes === 'number' ? override.deviceMinutes : target.deviceMinutes,
    historyMinutes: typeof override.historyMinutes === 'number' ? override.historyMinutes : target.historyMinutes,
    remoteMinutes: typeof override.remoteMinutes === 'number' ? override.remoteMinutes : target.remoteMinutes,
  };
}

function normalizePersistedRemoteTarget(target: PersistedTarget): TrackedTarget {
  return {
    id: target.id,
    type: target.type ?? 'app',
    name: target.name ?? target.id,
    subtitle: target.subtitle ?? 'From cloud sync',
    icon: target.icon ?? (target.type === 'website' ? 'www' : '⌘'),
    accent: target.accent ?? colors.gray1000,
    enabled: typeof target.enabled === 'boolean' ? target.enabled : true,
    minutes: typeof target.minutes === 'number' ? target.minutes : target.remoteMinutes ?? 0,
    deviceMinutes: target.deviceMinutes,
    historyMinutes: target.historyMinutes,
    remoteMinutes: target.remoteMinutes,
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
  return deviceMinutes + historyMinutes + cloudMinutes;
}

function withDeviceMinutes(target: TrackedTarget, deviceMinutes: number): TrackedTarget {
  return {
    ...target,
    deviceMinutes,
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

function withRemoteMinutes(target: TrackedTarget, cloudMinutes: number): TrackedTarget {
  return {
    ...target,
    remoteMinutes: cloudMinutes,
    minutes: totalTargetMinutes(target, { remoteMinutes: cloudMinutes }),
  };
}

function authorizationLabel(kind: 'native' | 'mock', authorization: ScreenTimeAuthorization): string {
  if (kind === 'mock') {
    return 'Demo Feed';
  }

  switch (authorization) {
    case 'authorized':
      return 'Live Apple Devices';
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
    return 'Choose ScrollCost in Usage Access, turn access on, then return and sync again.';
  }

  if (authorization === 'authorizedLimited') {
    return 'Screen Time permission is granted, but iOS has not granted app-and-website usage data access. Rebuild/reinstall with the Family Controls App and Website Usage entitlement and a matching provisioning profile, then request access again.';
  }

  return 'Grant Screen Time data access, then return and sync again. To include iPad, Mac, and other Apple devices, enable Screen Time “Share Across Devices” in Settings on those devices.';
}

function minutesByRemoteTarget(response: RemoteDailyUsageResponse): Map<string, number> {
  return new Map(response.totals.map((entry) => [entry.targetId, remoteMinutes(entry.durationMs)]));
}

function remoteTargetFromEntry(entry: RemoteDailyUsageTotal): TrackedTarget {
  const cloudMinutes = remoteMinutes(entry.durationMs);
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
    enabled: true,
    minutes: cloudMinutes,
    deviceMinutes: 0,
    historyMinutes: 0,
    remoteMinutes: cloudMinutes,
    macosBundleIdentifiers: entry.bundleIdentifier ? [entry.bundleIdentifier] : undefined,
    domains: entry.domain ? [entry.domain] : undefined,
  };
}

function mergeRemoteTargets(targets: TrackedTarget[], response: RemoteDailyUsageResponse): TrackedTarget[] {
  const minutesByTarget = minutesByRemoteTarget(response);
  const existingIds = new Set(targets.map((target) => target.id));
  const merged = targets.map((target) => withRemoteMinutes(target, minutesByTarget.get(target.id) ?? 0));
  const remoteOnlyTargets = response.totals
    .filter((entry) => !existingIds.has(entry.targetId) && remoteMinutes(entry.durationMs) > 0)
    .map((entry) => remoteTargetFromEntry(entry));

  return [...merged, ...remoteOnlyTargets];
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

export default function App() {
  const provider = useMemo(() => getScreenTimeProvider(), []);
  const [targets, setTargets] = useState<TrackedTarget[]>(defaultTargets);
  const [hourlyValue, setHourlyValue] = useState('300');
  const [currency, setCurrency] = useState<CurrencyCode>('INR');
  const [dailyLimitHours, setDailyLimitHours] = useState('2');
  const [digestTime, setDigestTime] = useState('21:30');
  const [authorization, setAuthorization] = useState<ScreenTimeAuthorization>('notDetermined');
  const [historyImportSummary, setHistoryImportSummary] = useState<BrowserHistoryImportSummary | null>(null);
  const [syncApiUrl, setSyncApiUrl] = useState('');
  const [syncToken, setSyncToken] = useState('');
  const [cloudSyncSummary, setCloudSyncSummary] = useState<RemoteDailyUsageResponse | null>(null);
  const [hydrated, setHydrated] = useState(false);
  const [syncing, setSyncing] = useState(false);
  const [importingHistory, setImportingHistory] = useState(false);
  const [cloudSyncing, setCloudSyncing] = useState(false);
  const [exportingScreenTime, setExportingScreenTime] = useState(false);
  const [screenTimeExportSummary, setScreenTimeExportSummary] = useState<ScreenTimeExportSummary | null>(null);

  const rate = parsePositiveNumber(hourlyValue, 0);
  const limitMinutes = Math.round(parsePositiveNumber(dailyLimitHours, 0) * 60);
  const totalMinutes = sumMinutes(targets);
  const totalCost = calculateCost(totalMinutes, rate);
  const projectionMinutes = dailyProjection(totalMinutes);
  const projectionCost = calculateCost(projectionMinutes, rate);
  const weeklySeries = buildWeeklySeries(Math.max(totalMinutes, 60));
  const maxWeeklyMinutes = Math.max(...weeklySeries.map((point) => point.minutes));
  const maxTargetMinutes = Math.max(1, ...targets.map((target) => target.minutes));
  const progress = limitMinutes > 0 ? Math.min(totalMinutes / limitMinutes, 1) : 0;
  const overLimit = limitMinutes > 0 && totalMinutes > limitMinutes;
  const digest = parseDigestTime(digestTime);
  const apps = targets.filter((target) => target.type === 'app');
  const websites = targets.filter((target) => target.type === 'website');
  const activeTargetCount = targets.filter((target) => target.enabled).length;
  const cloudConfigured = hasSyncConfig(syncApiUrl, syncToken);
  const cloudMinutes = cloudSyncSummary ? remoteMinutes(cloudSyncSummary.totals.reduce((total, entry) => total + entry.durationMs, 0)) : 0;
  const needsNativeAccess = provider.kind === 'native' && !canReadNativeUsage(provider.kind, authorization);
  const statusLabel = authorizationLabel(provider.kind, authorization);
  const accessButtonLabel = authorization === 'authorizedLimited' ? 'Complete Access' : 'Enable Access';

  useEffect(() => {
    let mounted = true;

    async function hydrateSettings() {
      try {
        const stored = await AsyncStorage.getItem(SETTINGS_KEY);
        if (!stored || !mounted) {
          return;
        }

        const parsed = JSON.parse(stored) as Partial<PersistedSettings>;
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
        setTargets(mergePersistedTargets(parsed.targets));
      } catch (error) {
        console.warn('Failed to hydrate ScrollCost settings', error);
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
        historyMinutes: target.historyMinutes,
        remoteMinutes: target.remoteMinutes,
        androidPackageNames: target.androidPackageNames,
        iosBundleIdentifiers: target.iosBundleIdentifiers,
        macosBundleIdentifiers: target.macosBundleIdentifiers,
        domains: target.domains,
      })),
    };

    AsyncStorage.setItem(SETTINGS_KEY, JSON.stringify(settings)).catch((error) => {
      console.warn('Failed to persist ScrollCost settings', error);
    });
  }, [currency, dailyLimitHours, digestTime, hourlyValue, hydrated, syncApiUrl, syncToken, targets]);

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
        const remoteUsage = await fetchRemoteDailyUsage({ apiUrl: syncApiUrl, syncToken }, new Date());
        if (cancelled) {
          return;
        }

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

      const [usage, remoteUsage] = await Promise.all([
        provider.getDailyUsage(new Date(), targets),
        pullCloudUsage().catch((error) => {
          console.warn('Failed to pull cloud usage', error);
          return null;
        }),
      ]);

      setTargets((currentTargets) => {
        const withNativeUsage = currentTargets.map((target) => {
          const sample = usage.find((item) => item.targetId === target.id);
          return sample ? withDeviceMinutes(target, sample.minutes) : target;
        });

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

  function toggleTarget(targetId: string, enabled: boolean) {
    setTargets((currentTargets) =>
      currentTargets.map((target) => (target.id === targetId ? { ...target, enabled } : target)),
    );
  }

  async function handleImportBrowserHistory() {
    setImportingHistory(true);
    try {
      const picked = await importBrowserHistoryFile(new Date(), targets);
      if (picked.canceled) {
        return;
      }

      setHistoryImportSummary(picked.result.summary);
      setTargets((currentTargets) =>
        currentTargets.map((target) => withHistoryMinutes(target, picked.result.minutesByTargetId[target.id] ?? 0)),
      );

      Alert.alert(
        'Browser History Imported',
        `${picked.result.summary.matchedVisits} visits matched your tracked domains for ${picked.result.summary.selectedDayLabel}.`,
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
      const remoteUsage = await fetchRemoteDailyUsage({ apiUrl: syncApiUrl, syncToken }, new Date());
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
          title: 'ScrollCost Screen Time Export',
          url: fileUri,
          message: `ScrollCost Screen Time export for ${localDateKey(exportDate)} (${detailedUsage.length} detailed rows).`,
        },
        {
          subject: 'ScrollCost Screen Time Export',
        },
      );

      if (provider.kind === 'native' && latestAuthorization !== 'authorized') {
        Alert.alert('Export Created Without Raw iOS Rows', screenTimeAccessMessage(latestAuthorization));
      } else if (detailedUsage.length === 0) {
        Alert.alert('Export Created', 'The JSON file includes target totals, but no raw app/domain rows were available for the selected day.');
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
        Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily ScrollCost digest.');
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
        Alert.alert('Digest Scheduled', `ScrollCost will calculate live device usage every day at ${digest.label}.`);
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
      Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily ScrollCost digest.');
      return;
    }

    setDigestTime(digest.label);
    Alert.alert('Digest Scheduled', `ScrollCost will send your scrolling cost every day at ${digest.label}.`);
  }

  async function handleSendPreview() {
    const sent = await sendTestDigest(totalCost, currency, totalMinutes);
    Alert.alert(sent ? 'Preview Sent' : 'Notifications Disabled', sent ? 'Check your notification shade.' : 'Enable notifications to send a preview.');
  }

  return (
    <SafeAreaView style={styles.safeArea}>
      <StatusBar barStyle="dark-content" />
      <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={styles.keyboardView}>
        <ScrollView contentContainerStyle={styles.content} showsVerticalScrollIndicator={false}>
          <View style={styles.header}>
            <View style={styles.brandRow}>
              <View style={styles.brandMark}>
                <Text style={styles.brandMarkText}>$</Text>
              </View>
              <View style={styles.brandCopy}>
                <Text style={styles.appName}>ScrollCost</Text>
                <Text style={styles.appSubtitle}>Put a number on the feed.</Text>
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

          <Card style={styles.heroCard}>
            <View style={styles.heroTopRow}>
              <View style={styles.heroCopy}>
                <Text style={styles.eyebrow}>Today’s Scroll Spend</Text>
                <Text style={styles.heroAmount}>{formatCurrency(totalCost, currency)}</Text>
                <Text style={styles.heroDescription}>
                  {formatDuration(totalMinutes)} across {activeTargetCount} tracked apps and websites at {currencySymbols[currency]}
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

            <View style={styles.progressBlock}>
              <View style={styles.progressLabels}>
                <Text style={styles.progressLabel}>Daily Budget</Text>
                <Text style={[styles.progressValue, overLimit ? styles.dangerText : null]}>
                  {limitMinutes > 0
                    ? overLimit
                      ? `${formatDuration(totalMinutes - limitMinutes)} over`
                      : `${formatDuration(limitMinutes - totalMinutes)} left`
                    : 'No limit set'}
                </Text>
              </View>
              <View style={styles.progressTrack}>
                <View style={[styles.progressFill, { width: `${progress * 100}%` }, overLimit ? styles.progressFillDanger : null]} />
              </View>
            </View>

            <View style={styles.statGrid}>
              <Stat label="Projected Today" value={formatCurrency(projectionCost, currency)} detail={formatDuration(projectionMinutes)} />
              <Stat label="Notification" value={digest.label} detail="Daily digest" />
              <Stat label="Tracked" value={`${activeTargetCount}`} detail="Apps + sites" />
            </View>

            <View style={styles.quoteBox}>
              <Text style={styles.quoteText}>“Once you put a number on what an hour is worth, scrolling gets harder to justify.”</Text>
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Tracked Apps"
              title="Social App Cost"
              description="Toggle the apps that should count toward the end-of-day money digest."
            />
            <View style={styles.targetList}>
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
              title="Scrollable Domains"
              description="Use this for Safari, Chrome, or browser-based feeds once website usage is connected."
            />
            <View style={styles.targetList}>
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
              description="Bring in Chrome, Safari, or Takeout history exports to estimate time spent on tracked domains."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Mobile operating systems do not allow silent browser-history reads. Import a CSV, JSON, HTML, or text export and ScrollCost will match domains for today.
              </Text>
              <Button onPress={handleImportBrowserHistory} disabled={importingHistory} style={styles.historyImportButton}>
                {importingHistory ? 'Importing…' : 'Import Browser History'}
              </Button>
            </View>
            {historyImportSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="Matched Visits" value={`${historyImportSummary.matchedVisits}`} detail={`${historyImportSummary.selectedDayLabel}`} />
                <Stat label="Estimated Time" value={formatDuration(historyImportSummary.estimatedMinutes)} detail="From history" />
                <Stat label="Source" value={historyImportSummary.source.toUpperCase()} detail={historyImportSummary.fileName} />
              </View>
            ) : null}
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Cloud Sync"
              title="Mac + Chrome Usage"
              description="Connect the Cloudflare Worker, then pull foreground Mac app time and Chrome domain tracking into this iOS dashboard."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Deploy the Worker, create a sync token here, then paste the same Worker URL and token into the Mac tracker and Chrome extension.
              </Text>
            </View>
            <View style={styles.inputGrid}>
              <Field
                autoCapitalize="none"
                keyboardType="url"
                label="Worker URL"
                onChangeText={setSyncApiUrl}
                placeholder="https://scrollcost-api.your-subdomain.workers.dev"
                value={syncApiUrl}
              />
              <Field
                autoCapitalize="none"
                keyboardType="default"
                label="Sync Token"
                onChangeText={setSyncToken}
                placeholder="Create or paste token"
                value={syncToken}
              />
            </View>
            <View style={styles.actionRow}>
              <Button onPress={handleCreateSyncToken} disabled={cloudSyncing} style={styles.actionButton}>
                {syncToken ? 'New Token' : 'Create Token'}
              </Button>
              <Button onPress={handlePullCloudUsage} disabled={cloudSyncing || !cloudConfigured} variant="secondary" style={styles.actionButton}>
                {cloudSyncing ? 'Syncing…' : 'Pull Cloud Usage'}
              </Button>
            </View>
            {cloudSyncSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="Cloud Time" value={formatDuration(cloudMinutes)} detail={cloudSyncSummary.localDate} />
                <Stat label="Targets" value={`${cloudSyncSummary.totals.length}`} detail="From Mac + Chrome" />
                <Stat label="Status" value="Connected" detail="Cloudflare Worker" />
              </View>
            ) : null}
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Export"
              title="Detailed Screen Time Data"
              description="Share a JSON export with today’s target totals, source breakdowns, cloud/history summaries, and raw iOS app/domain rows when available."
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

          <Card>
            <SectionHeader
              eyebrow="Trend"
              title="7-Day Scroll Cost"
              description="A quick sense of whether the number is moving in the right direction."
            />
            <View style={styles.chartRow}>
              {weeklySeries.map((point) => {
                const barHeight = Math.max(10, (point.minutes / maxWeeklyMinutes) * 116);
                const cost = calculateCost(point.minutes, rate);
                const isToday = point.label === 'Today';

                return (
                  <View key={point.label} style={styles.chartItem}>
                    <Text style={[styles.chartValue, isToday ? styles.chartValueActive : null]}>{formatCurrency(cost, currency)}</Text>
                    <View style={styles.chartTrack}>
                      <View style={[styles.chartBar, { height: barHeight }, isToday ? styles.chartBarActive : null]} />
                    </View>
                    <Text style={[styles.chartLabel, isToday ? styles.chartLabelActive : null]}>{point.label}</Text>
                  </View>
                );
              })}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Settings"
              title="Cost Formula"
              description="ScrollCost multiplies tracked minutes by the hourly value you choose."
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
              description="This build includes a native provider. Expo Go still uses the demo feed; development and production builds use real platform APIs."
            />
            <View style={styles.connectorRows}>
              <ConnectorRow platform="iOS" detail="FamilyControls authorization and DeviceActivity data reads on iOS 26.4+ with Screen Time data access across all Screen Time shared Apple devices" />
              <ConnectorRow platform="Android" detail="UsageStatsManager event reads plus a native alarm receiver for live daily digests" />
              <ConnectorRow platform="Cloudflare" detail="Worker + D1 sync receives Mac foreground app totals and Chrome active-domain totals" />
              <ConnectorRow platform="Websites" detail="iOS DeviceActivity can return web-domain activity; Android and older iOS builds can use explicit browser-history import or Chrome extension sync" />
            </View>
          </Card>

          {!hydrated ? (
            <View style={styles.loadingOverlay}>
              <ActivityIndicator color={colors.gray1000} />
              <Text style={styles.loadingText}>Loading settings…</Text>
            </View>
          ) : null}
        </ScrollView>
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
  const cost = calculateCost(target.enabled ? target.minutes : 0, hourlyValue);
  const width = `${Math.max(5, (target.minutes / maxMinutes) * 100)}%` as `${number}%`;
  const sourceBadges = [
    target.historyMinutes ? `${formatDuration(target.historyMinutes)} web history` : null,
    target.remoteMinutes ? `${formatDuration(target.remoteMinutes)} cloud` : null,
  ].filter(Boolean);
  const sourceDetail = sourceBadges.length > 0 ? `${target.subtitle} · ${sourceBadges.join(' · ')}` : target.subtitle;

  return (
    <View style={[styles.targetRow, !target.enabled ? styles.targetRowDisabled : null]}>
      <View style={[styles.targetIcon, { backgroundColor: target.enabled ? target.accent : colors.gray300 }]}>
        <Text style={styles.targetIconText}>{target.icon}</Text>
      </View>
      <View style={styles.targetMiddle}>
        <View style={styles.targetNameRow}>
          <Text style={styles.targetName}>{target.name}</Text>
          <Text style={styles.targetDuration}>{formatDuration(target.minutes)}</Text>
        </View>
        <Text style={styles.targetSubtitle}>{sourceDetail}</Text>
        <View style={styles.targetBarTrack}>
          <View style={[styles.targetBarFill, { width, backgroundColor: target.accent, opacity: target.enabled ? 1 : 0.35 }]} />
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
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: radius.md,
    backgroundColor: colors.gray1000,
  },
  brandMarkText: {
    ...typography.heading24,
    color: colors.background100,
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
  chartRow: {
    height: 184,
    marginTop: spacing[6],
    flexDirection: 'row',
    alignItems: 'flex-end',
    justifyContent: 'space-between',
    gap: spacing[2],
  },
  chartItem: {
    flex: 1,
    alignItems: 'center',
    gap: spacing[2],
  },
  chartValue: {
    ...typography.label12,
    color: colors.gray800,
    fontVariant: ['tabular-nums'],
  },
  chartValueActive: {
    color: colors.primary,
    fontWeight: '600',
  },
  chartTrack: {
    height: 116,
    width: '100%',
    justifyContent: 'flex-end',
    borderRadius: radius.full,
    backgroundColor: colors.gray100,
    overflow: 'hidden',
  },
  chartBar: {
    width: '100%',
    borderRadius: radius.full,
    backgroundColor: colors.gray400,
  },
  chartBarActive: {
    backgroundColor: colors.gray1000,
  },
  chartLabel: {
    ...typography.label12,
    color: colors.secondary,
  },
  chartLabelActive: {
    color: colors.primary,
    fontWeight: '600',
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
