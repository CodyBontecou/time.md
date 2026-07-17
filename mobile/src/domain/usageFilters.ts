import type {
  TrackedTarget,
  UsagePoint,
  UsageRange,
  UsageSource,
  UsageSourceMinutes,
} from '../types';

export const allUsageSources: UsageSource[] = ['mac', 'web', 'mobile'];

export const usageRangeDays: Record<UsageRange, number> = {
  day: 1,
  week: 7,
  month: 30,
  year: 365,
};

export const usageRangeLabels: Record<UsageRange, string> = {
  day: 'Today',
  week: 'Last 7 Days',
  month: 'Last 30 Days',
  year: 'Last 365 Days',
};

export const usageSourceLabels: Record<UsageSource, string> = {
  mac: 'Mac',
  web: 'Web',
  mobile: 'iOS',
};

export type ArchivedTargetUsage = Pick<
  TrackedTarget,
  'id' | 'type' | 'name' | 'subtitle' | 'icon' | 'accent' | 'enabled'
> & {
  sourceMinutes: UsageSourceMinutes;
};

export type DailyUsageSnapshot = {
  localDay: string;
  targets: ArchivedTargetUsage[];
  hourlyMobileMinutes: number[];
  observedSources: UsageSource[];
  updatedAtMs: number;
};

export type UsageArchive = Record<string, DailyUsageSnapshot>;

export type FilteredUsage = {
  targets: TrackedTarget[];
  totalMinutes: number;
  averageDailyMinutes: number;
  trendPoints: UsagePoint[];
  hourlyMinutes: number[];
  expectedDays: number;
  coveredDays: number;
  sourceCoverageDays: number;
  periodLabel: string;
  sourceLabel: string;
  rangeStartLabel: string;
  rangeEndLabel: string;
  usesHourlyTrend: boolean;
};

export function emptySourceMinutes(): UsageSourceMinutes {
  return { mac: 0, web: 0, mobile: 0 };
}

export function normalizeSourceMinutes(value: Partial<UsageSourceMinutes> | undefined): UsageSourceMinutes {
  return {
    mac: finiteMinutes(value?.mac),
    web: finiteMinutes(value?.web),
    mobile: finiteMinutes(value?.mobile),
  };
}

const browserBundleIdentifiers = [
  'app.zen-browser.zen',
  'com.android.chrome',
  'com.apple.mobilesafari',
  'com.apple.safari',
  'com.brave.browser',
  'com.brave.ios.browser',
  'com.duckduckgo.macos.browser',
  'com.duckduckgo.mobile.android',
  'com.duckduckgo.mobile.ios',
  'com.google.chrome',
  'com.google.chrome.ios',
  'com.google.ios.chrome',
  'com.kagi.kagi',
  'com.kagi.kagimacos',
  'com.microsoft.edgemac',
  'com.microsoft.emmx',
  'com.microsoft.msedge',
  'com.microsoft.msedge.ios',
  'com.opera.browser',
  'com.operasoftware.coast',
  'com.operasoftware.opera',
  'com.vivaldi.browser',
  'com.vivaldi.vivaldi',
  'company.thebrowser.browser',
  'org.mozilla.firefox',
  'org.mozilla.firefox_beta',
  'org.mozilla.fenix',
  'org.mozilla.ios.firefox',
  'com.sec.android.app.sbrowser',
];

const browserDisplayNames = /^(arc|brave|chrome|duckduckgo|firefox|google chrome|microsoft edge|opera|orion|safari|vivaldi|zen browser)$/i;

type BrowserTargetIdentity = Pick<TrackedTarget, 'id' | 'type' | 'name'> & Partial<Pick<
  TrackedTarget,
  'androidPackageNames' | 'iosBundleIdentifiers' | 'macosBundleIdentifiers'
>>;

export function isBrowserTarget(target: BrowserTargetIdentity): boolean {
  if (target.type !== 'app') {
    return false;
  }
  if (browserDisplayNames.test(target.name.trim())) {
    return true;
  }

  const identifiers = [
    target.id,
    ...(target.androidPackageNames ?? []),
    ...(target.iosBundleIdentifiers ?? []),
    ...(target.macosBundleIdentifiers ?? []),
  ].map((identifier) => identifier.toLowerCase());
  return browserBundleIdentifiers.some((bundleIdentifier) =>
    identifiers.some((identifier) => identifier === bundleIdentifier || identifier.includes(`:${bundleIdentifier}`)));
}

export function attributeBrowserMinutesToWeb(
  target: BrowserTargetIdentity,
  value: Partial<UsageSourceMinutes> | undefined,
): UsageSourceMinutes {
  const minutes = normalizeSourceMinutes(value);
  if (isBrowserTarget(target)) {
    minutes.web += minutes.mac + minutes.mobile;
    minutes.mac = 0;
    minutes.mobile = 0;
  }
  return minutes;
}

export function sourceMinutesForTarget(target: TrackedTarget): UsageSourceMinutes {
  if (target.sourceMinutes) {
    return normalizeSourceMinutes(target.sourceMinutes);
  }

  const historyMinutes = finiteMinutes(target.historyMinutes);
  const remoteMinutes = finiteMinutes(target.remoteMinutes);
  const deviceMinutes = finiteMinutes(
    target.deviceMinutes
      ?? Math.max(0, target.minutes - historyMinutes - remoteMinutes),
  );
  const deviceSources = normalizeSourceMinutes(target.deviceSourceMinutes);
  const classifiedDeviceMinutes = sumSourceMinutes(deviceSources);
  if (classifiedDeviceMinutes <= 0 && deviceMinutes > 0) {
    deviceSources[target.type === 'website' ? 'web' : 'mobile'] = deviceMinutes;
  } else if (classifiedDeviceMinutes > 0 && classifiedDeviceMinutes !== deviceMinutes) {
    const scale = deviceMinutes / classifiedDeviceMinutes;
    for (const source of allUsageSources) {
      deviceSources[source] *= scale;
    }
  }

  const remoteSources = normalizeSourceMinutes(target.remoteSourceMinutes);
  const classifiedRemoteMinutes = sumSourceMinutes(remoteSources);
  const remoteRemainder = Math.max(0, remoteMinutes - classifiedRemoteMinutes);

  const result = emptySourceMinutes();
  if (target.type === 'website') {
    result.web = Math.max(sumSourceMinutes(deviceSources), historyMinutes);
  } else {
    result.mac = deviceSources.mac;
    result.web = deviceSources.web + historyMinutes;
    result.mobile = deviceSources.mobile;
  }

  result.mac += remoteSources.mac;
  result.web += remoteSources.web;
  result.mobile += remoteSources.mobile;

  if (remoteRemainder > 0) {
    if (target.type === 'website') {
      result.web += remoteRemainder;
    } else {
      // v2 only knew that app activity was remote. Mac is the safest legacy
      // attribution because the original remote clients were macOS + Chrome.
      result.mac += remoteRemainder;
    }
  }

  return attributeBrowserMinutesToWeb(target, result);
}

export function sumSourceMinutes(minutes: Partial<UsageSourceMinutes>): number {
  return allUsageSources.reduce((total, source) => total + finiteMinutes(minutes[source]), 0);
}

export function minutesForSources(
  minutes: Partial<UsageSourceMinutes>,
  selectedSources: ReadonlySet<UsageSource> | UsageSource[],
): number {
  const selected = selectedSources instanceof Set ? selectedSources : new Set(selectedSources);
  return allUsageSources.reduce(
    (total, source) => total + (selected.has(source) ? finiteMinutes(minutes[source]) : 0),
    0,
  );
}

export function createDailyUsageSnapshot(
  localDay: string,
  targets: TrackedTarget[],
  hourlyMobileMinutes: number[],
  observedSources: Iterable<UsageSource> = [],
  updatedAtMs: number = Date.now(),
): DailyUsageSnapshot {
  const observedSourceSet = new Set(observedSources);
  return {
    localDay,
    targets: targets.flatMap<ArchivedTargetUsage>((target) => {
      const sourceMinutes = sourceMinutesForTarget(target);
      if (sumSourceMinutes(sourceMinutes) <= 0) {
        return [];
      }
      return [{
        id: target.id,
        type: target.type,
        name: target.name,
        subtitle: target.subtitle,
        icon: target.icon,
        accent: target.accent,
        enabled: target.enabled,
        sourceMinutes,
      }];
    }),
    hourlyMobileMinutes: Array.from(
      { length: 24 },
      (_, hour) => finiteMinutes(hourlyMobileMinutes[hour]),
    ),
    observedSources: allUsageSources.filter((source) => observedSourceSet.has(source)),
    updatedAtMs,
  };
}

export function withUsageSnapshot(
  archive: UsageArchive,
  snapshot: DailyUsageSnapshot,
  retainedDays: number = 370,
): UsageArchive {
  const next = { ...archive, [snapshot.localDay]: snapshot };
  const retainedKeys = Object.keys(next).sort().slice(-retainedDays);
  return Object.fromEntries(retainedKeys.map((key) => [key, next[key]]));
}

export function sanitizeUsageArchive(value: unknown): UsageArchive {
  if (!isRecord(value)) {
    return {};
  }

  const entries = Object.entries(value).flatMap<[string, DailyUsageSnapshot]>(([key, rawSnapshot]) => {
    if (!isRecord(rawSnapshot) || typeof rawSnapshot.localDay !== 'string' || !Array.isArray(rawSnapshot.targets)) {
      return [];
    }

    const targets = rawSnapshot.targets.flatMap<ArchivedTargetUsage>((rawTarget) => {
      if (!isRecord(rawTarget)
        || typeof rawTarget.id !== 'string'
        || (rawTarget.type !== 'app' && rawTarget.type !== 'website')
        || typeof rawTarget.name !== 'string') {
        return [];
      }

      return [{
        id: rawTarget.id,
        type: rawTarget.type,
        name: rawTarget.name,
        subtitle: typeof rawTarget.subtitle === 'string' ? rawTarget.subtitle : '',
        icon: typeof rawTarget.icon === 'string' ? rawTarget.icon : (rawTarget.type === 'website' ? 'www' : '⌘'),
        accent: typeof rawTarget.accent === 'string' ? rawTarget.accent : '#171717',
        enabled: typeof rawTarget.enabled === 'boolean' ? rawTarget.enabled : rawTarget.type === 'app',
        sourceMinutes: attributeBrowserMinutesToWeb(
          { id: rawTarget.id, type: rawTarget.type, name: rawTarget.name },
          isRecord(rawTarget.sourceMinutes) ? rawTarget.sourceMinutes as Partial<UsageSourceMinutes> : undefined,
        ),
      }];
    });

    const rawHourlyMinutes = Array.isArray(rawSnapshot.hourlyMobileMinutes)
      ? rawSnapshot.hourlyMobileMinutes
      : [];
    const hourlyMobileMinutes = Array.from(
      { length: 24 },
      (_, hour) => finiteMinutes(rawHourlyMinutes[hour]),
    );

    const rawObservedSources = Array.isArray(rawSnapshot.observedSources)
      ? rawSnapshot.observedSources
      : [];
    const observedSources = allUsageSources.filter((source) => rawObservedSources.includes(source));
    if (observedSources.length === 0 && targets.length > 0) {
      for (const source of allUsageSources) {
        if (targets.some((target) => target.sourceMinutes[source] > 0)) {
          observedSources.push(source);
        }
      }
    }

    return [[key, {
      localDay: rawSnapshot.localDay,
      targets,
      hourlyMobileMinutes,
      observedSources,
      updatedAtMs: finiteNumber(rawSnapshot.updatedAtMs, 0),
    }]];
  });

  return Object.fromEntries(entries.sort(([left], [right]) => left.localeCompare(right)).slice(-370));
}

export function localDayKey(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

export function localDayKeysForRange(range: UsageRange, today: Date = new Date()): string[] {
  const dayCount = usageRangeDays[range];
  return Array.from({ length: dayCount }, (_, index) => {
    const date = new Date(today);
    date.setHours(12, 0, 0, 0);
    date.setDate(date.getDate() - (dayCount - 1 - index));
    return localDayKey(date);
  });
}

export function parseLocalDay(localDay: string): Date {
  const [year, month, day] = localDay.split('-').map(Number);
  const date = new Date(year, Math.max(0, (month || 1) - 1), day || 1, 12, 0, 0, 0);
  return Number.isFinite(date.getTime()) ? date : new Date(0);
}

export function aggregateFilteredUsage({
  archive,
  currentTargets,
  legacyDailyTotals,
  range,
  selectedSources,
  today = new Date(),
}: {
  archive: UsageArchive;
  currentTargets: TrackedTarget[];
  legacyDailyTotals: Record<string, number>;
  range: UsageRange;
  selectedSources: ReadonlySet<UsageSource>;
  today?: Date;
}): FilteredUsage {
  const dayKeys = localDayKeysForRange(range, today);
  const definitionsById = new Map(currentTargets.map((target) => [target.id, target]));
  const aggregateById = new Map<string, ArchivedTargetUsage & { includedInFilteredTotal: boolean }>();
  const dailyPoints: Array<UsagePoint & { covered: boolean; localDay: string }> = [];
  const hourlyMinutes = Array.from({ length: 24 }, () => 0);
  const allSourcesSelected = allUsageSources.every((source) => selectedSources.has(source));
  let coveredDays = 0;
  let sourceCoverageDays = 0;
  let legacyUnattributedMinutes = 0;

  for (const localDay of dayKeys) {
    const snapshot = archive[localDay];
    let dayMinutes = 0;
    let dayCovered = false;

    if (snapshot) {
      const observedSources = new Set(snapshot.observedSources);
      const attributedSourceMinutesByTargetId = new Map<string, UsageSourceMinutes>();
      for (const archivedTarget of snapshot.targets) {
        const metadata = definitionsById.get(archivedTarget.id) ?? archivedTarget;
        const attributedMinutes = attributeBrowserMinutesToWeb(metadata, archivedTarget.sourceMinutes);
        attributedSourceMinutesByTargetId.set(archivedTarget.id, attributedMinutes);
        for (const source of allUsageSources) {
          if (attributedMinutes[source] > 0) {
            observedSources.add(source);
          }
        }
      }
      const hasIncludedBrowserUsage = selectedSources.has('web') && snapshot.targets.some((archivedTarget) => {
        const metadata = definitionsById.get(archivedTarget.id) ?? archivedTarget;
        const enabled = definitionsById.get(archivedTarget.id)?.enabled ?? archivedTarget.enabled;
        return enabled
          && isBrowserTarget(metadata)
          && (attributedSourceMinutesByTargetId.get(archivedTarget.id)?.web ?? 0) > 0;
      });

      dayCovered = allSourcesSelected
        ? observedSources.size > 0
        : [...selectedSources].every((source) => observedSources.has(source));
      if (dayCovered) {
        coveredDays += 1;
        sourceCoverageDays += 1;
      }
      for (const archivedTarget of snapshot.targets) {
        const currentDefinition = definitionsById.get(archivedTarget.id);
        const metadata = currentDefinition ?? archivedTarget;
        const attributedMinutes = attributedSourceMinutesByTargetId.get(archivedTarget.id)
          ?? attributeBrowserMinutesToWeb(metadata, archivedTarget.sourceMinutes);
        const selectedSourceMinutes = emptySourceMinutes();
        for (const source of allUsageSources) {
          if (selectedSources.has(source)) {
            selectedSourceMinutes[source] = finiteMinutes(attributedMinutes[source]);
          }
        }

        const selectedMinutes = sumSourceMinutes(selectedSourceMinutes);
        const enabled = currentDefinition?.enabled ?? archivedTarget.enabled;
        // If a browser app duration exists, it is the authoritative web total.
        // Domain rows remain visible as a breakdown but are excluded to prevent
        // counting the same browsing session twice. Domains become the fallback
        // total when Screen Time does not expose a recognizable browser app.
        const revealsDetectedWebsite = !allSourcesSelected
          && selectedSources.has('web')
          && archivedTarget.type === 'website'
          && !hasIncludedBrowserUsage;
        const includedInFilteredTotal = (enabled
          && !(archivedTarget.type === 'website' && hasIncludedBrowserUsage))
          || revealsDetectedWebsite;
        if (includedInFilteredTotal) {
          dayMinutes += selectedMinutes;
        }

        const existing = aggregateById.get(archivedTarget.id);
        if (existing) {
          for (const source of allUsageSources) {
            existing.sourceMinutes[source] += selectedSourceMinutes[source];
          }
          existing.enabled = enabled;
          existing.includedInFilteredTotal = includedInFilteredTotal;
        } else if (selectedMinutes > 0) {
          aggregateById.set(archivedTarget.id, {
            id: metadata.id,
            type: metadata.type,
            name: metadata.name,
            subtitle: metadata.subtitle,
            icon: metadata.icon,
            accent: metadata.accent,
            enabled,
            includedInFilteredTotal,
            sourceMinutes: selectedSourceMinutes,
          });
        }
      }

      if (selectedSources.has('mobile')) {
        snapshot.hourlyMobileMinutes.forEach((minutes, hour) => {
          hourlyMinutes[hour] += finiteMinutes(minutes);
        });
      }
    } else if (allSourcesSelected && Number.isFinite(legacyDailyTotals[localDay])) {
      // Old versions retained totals but no source/target attribution. Preserve
      // those totals in All mode without pretending they belong to a source.
      dayMinutes = Math.max(0, legacyDailyTotals[localDay]);
      legacyUnattributedMinutes += dayMinutes;
      dayCovered = true;
      coveredDays += 1;
      sourceCoverageDays += 1;
    }

    const date = parseLocalDay(localDay);
    dailyPoints.push({
      localDay,
      label: localDay === localDayKey(today)
        ? 'Today'
        : date.toLocaleDateString(undefined, { weekday: range === 'week' ? 'short' : undefined, month: range === 'week' ? undefined : 'short', day: range === 'week' ? undefined : 'numeric' }),
      minutes: Math.max(0, dayMinutes),
      covered: dayCovered,
    });
  }

  const targets = [...aggregateById.values()]
    .map<TrackedTarget>((target) => ({
      id: target.id,
      type: target.type,
      name: target.name,
      subtitle: target.subtitle,
      icon: target.icon,
      accent: target.accent,
      enabled: target.enabled,
      includedInFilteredTotal: target.includedInFilteredTotal,
      minutes: sumSourceMinutes(target.sourceMinutes),
      sourceMinutes: target.sourceMinutes,
      remoteSourceMinutes: {
        mac: target.sourceMinutes.mac,
        web: 0,
        mobile: 0,
      },
    }));

  if (legacyUnattributedMinutes > 0) {
    targets.push({
      id: '__legacy-unattributed-history',
      type: 'app',
      name: 'Older history',
      subtitle: 'All-sources total without target detail',
      icon: '…',
      accent: '#a8a8a8',
      enabled: true,
      includedInFilteredTotal: true,
      minutes: legacyUnattributedMinutes,
      sourceMinutes: emptySourceMinutes(),
    });
  }

  targets.sort((left, right) => {
    if (left.type !== right.type) {
      return left.type === 'app' ? -1 : 1;
    }
    return right.minutes - left.minutes || left.name.localeCompare(right.name);
  });

  const mobileOnly = selectedSources.size === 1 && selectedSources.has('mobile');
  const trendPoints = buildTrendPoints(range, dailyPoints, hourlyMinutes, mobileOnly);
  const totalMinutes = dailyPoints.reduce((total, point) => total + point.minutes, 0);
  const startDate = parseLocalDay(dayKeys[0]);
  const endDate = parseLocalDay(dayKeys[dayKeys.length - 1]);

  return {
    targets,
    totalMinutes,
    averageDailyMinutes: coveredDays > 0 ? totalMinutes / coveredDays : 0,
    trendPoints,
    hourlyMinutes,
    expectedDays: dayKeys.length,
    coveredDays,
    sourceCoverageDays,
    periodLabel: usageRangeLabels[range],
    sourceLabel: sourceFilterLabel(selectedSources),
    rangeStartLabel: startDate.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: range === 'year' ? 'numeric' : undefined }),
    rangeEndLabel: endDate.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: range === 'year' ? 'numeric' : undefined }),
    usesHourlyTrend: range === 'day' && mobileOnly && hourlyMinutes.some((minutes) => minutes > 0),
  };
}

export function sourceFilterLabel(selectedSources: ReadonlySet<UsageSource>): string {
  if (allUsageSources.every((source) => selectedSources.has(source))) {
    return 'All Sources';
  }
  return allUsageSources
    .filter((source) => selectedSources.has(source))
    .map((source) => usageSourceLabels[source])
    .join(' + ');
}

function buildTrendPoints(
  range: UsageRange,
  dailyPoints: Array<UsagePoint & { localDay: string }>,
  hourlyMinutes: number[],
  mobileOnly: boolean,
): UsagePoint[] {
  if (range === 'day' && mobileOnly && hourlyMinutes.some((minutes) => minutes > 0)) {
    return hourlyMinutes.map((minutes, hour) => ({
      label: hour === 0 ? '12a' : hour === 12 ? '12p' : hour < 12 ? `${hour}a` : `${hour - 12}p`,
      minutes: Math.max(0, Math.round(minutes)),
    }));
  }

  if (range !== 'year') {
    return dailyPoints.map(({ label, minutes }) => ({ label, minutes }));
  }

  const monthly = new Map<string, UsagePoint>();
  for (const point of dailyPoints) {
    const monthKey = point.localDay.slice(0, 7);
    const existing = monthly.get(monthKey);
    if (existing) {
      existing.minutes += point.minutes;
    } else {
      const date = parseLocalDay(`${monthKey}-01`);
      monthly.set(monthKey, {
        label: date.toLocaleDateString(undefined, { month: 'short' }),
        minutes: point.minutes,
      });
    }
  }
  return [...monthly.values()].map((point) => ({ ...point, minutes: Math.round(point.minutes) }));
}

function finiteMinutes(value: unknown): number {
  return Math.max(0, finiteNumber(value, 0));
}

function finiteNumber(value: unknown, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
