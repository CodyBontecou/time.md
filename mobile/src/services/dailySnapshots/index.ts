import type { ScreenTimeDetailedUsage, ScreenTimeProvider, ScreenTimeUsage } from '../screenTime/types';

export const DAILY_SNAPSHOT_SCHEMA = 'tech.isolated.timemd.cloudkit.daily-usage.v1';
export const DAILY_SNAPSHOT_VERSION = 1;

export type TimeMdDailyUsageEntry = {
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

export type TimeMdDailyUsageSnapshot = {
  schema: typeof DAILY_SNAPSHOT_SCHEMA;
  schemaVersion: typeof DAILY_SNAPSHOT_VERSION;
  app: string;
  generatedAt: string;
  localDay: string;
  sourceDeviceId: string;
  sourcePlatform: string;
  sourceAppVersion?: string;
  entries: TimeMdDailyUsageEntry[];
};

export async function buildAndroidDailySnapshot(
  provider: ScreenTimeProvider,
  date: Date,
  sourceDeviceId: string,
): Promise<TimeMdDailyUsageSnapshot> {
  const [dailyUsage, detailedUsage] = await Promise.all([
    provider.getDailyUsage(date),
    provider.getDetailedUsage?.(date) ?? Promise.resolve([]),
  ]);
  const localDay = localDateKey(date);
  const dayStart = new Date(date);
  dayStart.setHours(0, 0, 0, 0);

  const entries = [
    ...new Map(
      detailedEntries(detailedUsage, sourceDeviceId, dayStart).map((entry) => [entry.id, entry]),
    ).values(),
  ];
  const detailedMilliseconds = new Map<string, number>();
  for (const entry of entries) {
    detailedMilliseconds.set(
      entry.appName,
      (detailedMilliseconds.get(entry.appName) ?? 0) + entry.durationSeconds * 1000,
    );
  }

  for (const usage of dailyUsage) {
    const identifier = normalizedIdentifier(usage);
    const totalMs = Math.max(0, usage.rawMilliseconds ?? usage.minutes * 60_000);
    const remainderMs = Math.max(0, totalMs - (detailedMilliseconds.get(identifier) ?? 0));
    if (remainderMs < 1000) {
      continue;
    }
    entries.push({
      id: `android-aggregate:${identifier}`,
      sourceDeviceId,
      sourcePlatform: 'android',
      streamType: streamType(identifier, usage.displayName ?? usage.name, usage.type),
      appName: identifier,
      startTime: dayStart.toISOString(),
      durationSeconds: remainderMs / 1000,
      title: usage.displayName ?? usage.name,
      metadataHash: `android-aggregate:${identifier}`,
    });
  }

  return {
    schema: DAILY_SNAPSHOT_SCHEMA,
    schemaVersion: DAILY_SNAPSHOT_VERSION,
    app: 'time.md mobile',
    generatedAt: new Date().toISOString(),
    localDay,
    sourceDeviceId,
    sourcePlatform: 'android',
    entries: entries.sort((left, right) => left.startTime.localeCompare(right.startTime) || left.id.localeCompare(right.id)),
  };
}

export function parseDailySnapshot(value: unknown): TimeMdDailyUsageSnapshot {
  if (!isRecord(value)
    || value.schema !== DAILY_SNAPSHOT_SCHEMA
    || value.schemaVersion !== DAILY_SNAPSHOT_VERSION
    || typeof value.sourceDeviceId !== 'string'
    || value.sourceDeviceId.length === 0
    || typeof value.sourcePlatform !== 'string'
    || typeof value.localDay !== 'string'
    || !/^\d{4}-\d{2}-\d{2}$/.test(value.localDay)
    || !Array.isArray(value.entries)
    || value.entries.length > 50_000) {
    throw new Error('Invalid time.md daily snapshot.');
  }

  const sourceDayStart = Date.parse(`${value.localDay}T00:00:00.000Z`);
  if (!Number.isFinite(sourceDayStart)
    || new Date(sourceDayStart).toISOString().slice(0, 10) !== value.localDay) {
    throw new Error('Invalid time.md daily snapshot local day.');
  }
  const earliestEntryTime = sourceDayStart - 18 * 60 * 60 * 1000;
  const latestEntryTime = sourceDayStart + (24 + 18) * 60 * 60 * 1000;
  const entryIds = new Set<string>();
  const entries = value.entries.map((rawEntry) => {
    const startTimeMs = isRecord(rawEntry) && typeof rawEntry.startTime === 'string'
      ? Date.parse(rawEntry.startTime)
      : Number.NaN;
    const durationSeconds = isRecord(rawEntry) && typeof rawEntry.durationSeconds === 'number'
      ? rawEntry.durationSeconds
      : Number.NaN;
    if (!isRecord(rawEntry)
      || typeof rawEntry.id !== 'string'
      || rawEntry.id.length === 0
      || entryIds.has(rawEntry.id)
      || typeof rawEntry.appName !== 'string'
      || rawEntry.appName.length === 0
      || typeof rawEntry.streamType !== 'string'
      || typeof rawEntry.startTime !== 'string'
      || !Number.isFinite(startTimeMs)
      || typeof rawEntry.durationSeconds !== 'number'
      || !Number.isFinite(durationSeconds)
      || durationSeconds < 0
      || durationSeconds > 48 * 60 * 60
      || startTimeMs < earliestEntryTime
      || startTimeMs + durationSeconds * 1000 > latestEntryTime
      || (typeof rawEntry.sourceDeviceId === 'string' && rawEntry.sourceDeviceId !== value.sourceDeviceId)
      || (typeof rawEntry.sourcePlatform === 'string'
        && normalizePlatform(rawEntry.sourcePlatform) !== normalizePlatform(value.sourcePlatform as string))) {
      throw new Error('Invalid time.md daily snapshot entry.');
    }
    entryIds.add(rawEntry.id);
    return {
      id: rawEntry.id,
      sourceDeviceId: value.sourceDeviceId as string,
      sourcePlatform: value.sourcePlatform as string,
      streamType: rawEntry.streamType,
      appName: rawEntry.appName,
      startTime: rawEntry.startTime,
      durationSeconds: rawEntry.durationSeconds,
      url: typeof rawEntry.url === 'string' ? rawEntry.url : undefined,
      title: typeof rawEntry.title === 'string' ? rawEntry.title : undefined,
      metadataHash: typeof rawEntry.metadataHash === 'string' ? rawEntry.metadataHash : undefined,
    };
  });

  return {
    schema: DAILY_SNAPSHOT_SCHEMA,
    schemaVersion: DAILY_SNAPSHOT_VERSION,
    app: typeof value.app === 'string' ? value.app : 'time.md',
    generatedAt: typeof value.generatedAt === 'string' ? value.generatedAt : new Date(0).toISOString(),
    localDay: value.localDay,
    sourceDeviceId: value.sourceDeviceId,
    sourcePlatform: value.sourcePlatform,
    sourceAppVersion: typeof value.sourceAppVersion === 'string' ? value.sourceAppVersion : undefined,
    entries,
  };
}

function detailedEntries(
  usage: ScreenTimeDetailedUsage[],
  sourceDeviceId: string,
  dayStart: Date,
): TimeMdDailyUsageEntry[] {
  return usage.flatMap((item) => {
    const identifier = item.identifier.trim();
    const durationMs = Math.max(0, item.durationMs);
    if (!identifier || durationMs < 1000) {
      return [];
    }
    const startMs = Number.isFinite(item.startMs) ? item.startMs as number : dayStart.getTime();
    const endMs = Number.isFinite(item.endMs) ? item.endMs as number : startMs + durationMs;
    return [{
      id: `android-session:${identifier}:${Math.round(startMs)}:${Math.round(endMs)}`,
      sourceDeviceId,
      sourcePlatform: 'android',
      streamType: streamType(identifier, item.displayName, item.kind === 'webDomain' ? 'website' : 'app'),
      appName: identifier,
      startTime: new Date(startMs).toISOString(),
      durationSeconds: durationMs / 1000,
      title: item.displayName,
      metadataHash: `android-session:${identifier}:${Math.round(startMs)}:${Math.round(endMs)}`,
    }];
  });
}

function normalizedIdentifier(usage: ScreenTimeUsage): string {
  return usage.identifier.trim() || usage.targetId.trim() || usage.name.trim();
}

function streamType(_identifier: string, _displayName: string | undefined, type: 'app' | 'website'): string {
  // Browser package sessions stay app rows on the wire. Both clients recognize
  // the package and attribute its duration to Web without dropping the session
  // from overall screen-time totals. Only actual domain rows use web_usage.
  return type === 'website' ? 'web_usage' : 'app_usage';
}

function normalizePlatform(value: string): string {
  const normalized = value.toLowerCase();
  if (normalized.includes('android')) return 'android';
  if (normalized.includes('ios') || normalized.includes('iphone') || normalized.includes('ipad')) return 'ios';
  if (normalized.includes('mac')) return 'macos';
  return normalized;
}

function localDateKey(date: Date): string {
  const year = date.getFullYear();
  const month = `${date.getMonth() + 1}`.padStart(2, '0');
  const day = `${date.getDate()}`.padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
