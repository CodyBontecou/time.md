import assert from 'node:assert/strict';
import test from 'node:test';
import {
  aggregateFilteredUsage,
  createDailyUsageSnapshot,
  localDayKeysForRange,
  sourceMinutesForTarget,
  sumSourceMinutes,
  withUsageSnapshot,
} from './usageFilters';
import type { TrackedTarget, UsageSource } from '../types';

function target(overrides: Partial<TrackedTarget> & Pick<TrackedTarget, 'id' | 'name'>): TrackedTarget {
  return {
    id: overrides.id,
    type: overrides.type ?? 'app',
    name: overrides.name,
    subtitle: overrides.subtitle ?? 'Usage',
    icon: overrides.icon ?? 'T',
    accent: overrides.accent ?? '#006bff',
    minutes: overrides.minutes ?? 0,
    enabled: overrides.enabled ?? true,
    deviceMinutes: overrides.deviceMinutes ?? 0,
    deviceSourceMinutes: overrides.deviceSourceMinutes,
    historyMinutes: overrides.historyMinutes ?? 0,
    remoteMinutes: overrides.remoteMinutes ?? 0,
    remoteSourceMinutes: overrides.remoteSourceMinutes,
  };
}

function sources(...values: UsageSource[]): Set<UsageSource> {
  return new Set(values);
}

test('builds trailing local-calendar ranges across a DST boundary', () => {
  const keys = localDayKeysForRange('week', new Date(2024, 2, 11, 12));
  assert.deepEqual(keys, [
    '2024-03-05',
    '2024-03-06',
    '2024-03-07',
    '2024-03-08',
    '2024-03-09',
    '2024-03-10',
    '2024-03-11',
  ]);
});

test('classifies local and remote target minutes without changing reconciled totals', () => {
  const app = target({
    id: 'app:browser',
    name: 'Browser',
    minutes: 45,
    deviceMinutes: 30,
    historyMinutes: 5,
    remoteMinutes: 10,
    remoteSourceMinutes: { mac: 6, web: 4 },
  });
  const website = target({
    id: 'web:example.com',
    type: 'website',
    name: 'example.com',
    minutes: 35,
    deviceMinutes: 20,
    historyMinutes: 30,
    remoteMinutes: 5,
    remoteSourceMinutes: { web: 5 },
  });

  assert.deepEqual(sourceMinutesForTarget(app), { mac: 6, web: 9, mobile: 30 });
  assert.equal(sumSourceMinutes(sourceMinutesForTarget(app)), 45);
  assert.deepEqual(sourceMinutesForTarget(website), { mac: 0, web: 35, mobile: 0 });
  assert.equal(sumSourceMinutes(sourceMinutesForTarget(website)), 35);

  const sharedAppleUsage = target({
    id: 'app:shared',
    name: 'Shared App',
    minutes: 60,
    deviceMinutes: 60,
    deviceSourceMinutes: { mac: 40, mobile: 20 },
  });
  assert.deepEqual(sourceMinutesForTarget(sharedAppleUsage), { mac: 40, web: 0, mobile: 20 });

  const browser = target({
    id: 'icloud:app:company.thebrowser.browser',
    name: 'Arc',
    minutes: 95,
    remoteMinutes: 95,
    remoteSourceMinutes: { mac: 95 },
  });
  assert.deepEqual(sourceMinutesForTarget(browser), { mac: 0, web: 95, mobile: 0 });

  const androidChrome = target({
    id: 'app:android:com.android.chrome',
    name: 'Chrome',
    minutes: 30,
    deviceMinutes: 30,
    deviceSourceMinutes: { mobile: 30 },
  });
  assert.deepEqual(sourceMinutesForTarget(androidChrome), { mac: 0, web: 30, mobile: 0 });
});

test('filters a daily snapshot by Mac, Web, and Mobile attribution', () => {
  const today = new Date(2026, 6, 9, 12);
  const currentTargets = [
    target({ id: 'app:mobile', name: 'Mobile App', minutes: 60, deviceMinutes: 60 }),
    target({
      id: 'app:mac',
      name: 'Mac App',
      minutes: 120,
      remoteMinutes: 120,
      remoteSourceMinutes: { mac: 120 },
    }),
    target({
      id: 'web:example.com',
      type: 'website',
      name: 'example.com',
      minutes: 30,
      historyMinutes: 30,
      enabled: false,
    }),
  ];
  const snapshot = createDailyUsageSnapshot('2026-07-09', currentTargets, [0, 0, 15, 45], ['mac', 'web', 'mobile']);
  const archive = withUsageSnapshot({}, snapshot);

  const mac = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('mac'),
    today,
  });
  const web = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('web'),
    today,
  });
  const mobile = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('mobile'),
    today,
  });

  assert.equal(mac.totalMinutes, 120);
  assert.deepEqual(mac.targets.map((item) => item.name), ['Mac App']);
  assert.equal(web.totalMinutes, 30);
  assert.deepEqual(web.targets.map((item) => item.name), ['example.com']);
  assert.equal(web.targets[0]?.enabled, false);
  assert.equal(web.targets[0]?.includedInFilteredTotal, true);
  assert.equal(mobile.totalMinutes, 60);
  assert.equal(mobile.targets[0]?.enabled, true);
  assert.equal(mobile.targets[0]?.includedInFilteredTotal, true);
  assert.deepEqual(mobile.hourlyMinutes.slice(2, 4), [15, 45]);
  assert.equal(mobile.usesHourlyTrend, true);

  const all = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('mac', 'web', 'mobile'),
    today,
  });
  assert.equal(all.totalMinutes, 180);
  assert.equal(all.usesHourlyTrend, false);
  assert.equal(all.trendPoints.length, 1);
});

test('uses browser app duration as Web without double-counting domain breakdowns', () => {
  const today = new Date(2026, 6, 9, 12);
  const currentTargets = [
    target({
      id: 'icloud:app:company.thebrowser.browser',
      name: 'Arc',
      minutes: 95,
      remoteMinutes: 95,
      remoteSourceMinutes: { mac: 95 },
    }),
    target({
      id: 'web:example.com',
      type: 'website',
      name: 'example.com',
      minutes: 10,
      historyMinutes: 10,
      enabled: true,
    }),
  ];
  const archive = withUsageSnapshot(
    {},
    createDailyUsageSnapshot('2026-07-09', currentTargets, [], ['mac', 'web']),
  );

  const web = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('web'),
    today,
  });
  const mac = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('mac'),
    today,
  });

  assert.equal(web.totalMinutes, 95);
  assert.equal(web.targets.find((item) => item.name === 'Arc')?.includedInFilteredTotal, true);
  assert.equal(web.targets.find((item) => item.name === 'example.com')?.includedInFilteredTotal, false);
  assert.equal(mac.totalMinutes, 0);
});

test('uses legacy daily totals only for the All-sources view', () => {
  const today = new Date(2026, 6, 9, 12);
  const currentTargets = [target({ id: 'app:mobile', name: 'Mobile App', minutes: 60, deviceMinutes: 60 })];
  const archive = withUsageSnapshot(
    {},
    createDailyUsageSnapshot('2026-07-09', currentTargets, [], ['mobile']),
  );
  const legacyDailyTotals = { '2026-07-08': 45 };

  const all = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals,
    range: 'week',
    selectedSources: sources('mac', 'web', 'mobile'),
    today,
  });
  const mobile = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals,
    range: 'week',
    selectedSources: sources('mobile'),
    today,
  });

  assert.equal(all.totalMinutes, 105);
  assert.equal(all.coveredDays, 2);
  assert.equal(all.targets.find((item) => item.id === '__legacy-unattributed-history')?.minutes, 45);
  assert.equal(mobile.totalMinutes, 60);
  assert.equal(mobile.coveredDays, 1);
});

test('does not count an unobserved empty snapshot as coverage', () => {
  const today = new Date(2026, 6, 9, 12);
  const snapshot = createDailyUsageSnapshot('2026-07-09', [], [], []);
  const result = aggregateFilteredUsage({
    archive: withUsageSnapshot({}, snapshot),
    currentTargets: [],
    legacyDailyTotals: {},
    range: 'day',
    selectedSources: sources('mac', 'web', 'mobile'),
    today,
  });
  assert.equal(result.coveredDays, 0);
  assert.equal(result.averageDailyMinutes, 0);
});

test('groups a year trend into monthly buckets', () => {
  const today = new Date(2026, 6, 9, 12);
  const currentTargets = [target({ id: 'app:mobile', name: 'Mobile App', minutes: 60, deviceMinutes: 60 })];
  const archive = withUsageSnapshot(
    withUsageSnapshot(
      {},
      createDailyUsageSnapshot('2026-06-15', currentTargets, [], ['mobile']),
    ),
    createDailyUsageSnapshot('2026-07-09', currentTargets, [], ['mobile']),
  );

  const result = aggregateFilteredUsage({
    archive,
    currentTargets,
    legacyDailyTotals: {},
    range: 'year',
    selectedSources: sources('mobile'),
    today,
  });

  assert.ok(result.trendPoints.length >= 12 && result.trendPoints.length <= 13);
  assert.equal(result.totalMinutes, 120);
  assert.equal(result.trendPoints.at(-1)?.label, 'Jul');
});
