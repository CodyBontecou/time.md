import assert from 'node:assert/strict';
import test from 'node:test';
import { buildUsageExportPayload, exportDateRangeForPreset, isValidExportDateRange, renderUsageExport } from './exports';
import { createDailyUsageSnapshot } from './usageFilters';
import type { TrackedTarget } from '../types';

const targets: TrackedTarget[] = [
  {
    id: 'editor', type: 'app', name: 'Editor', subtitle: '', icon: 'E', accent: '#000', enabled: true, minutes: 45,
    sourceMinutes: { mac: 30, web: 0, mobile: 15 },
  },
  {
    id: 'news', type: 'website', name: 'News', subtitle: '', icon: 'N', accent: '#000', enabled: true, minutes: 20,
    sourceMinutes: { mac: 0, web: 20, mobile: 0 }, domains: ['news.test'],
  },
];

function payload(sources: Array<'mac' | 'web' | 'mobile'>) {
  const snapshot = createDailyUsageSnapshot('2026-07-10', targets, [5], sources, 1);
  return buildUsageExportPayload({
    archive: { '2026-07-10': snapshot }, authorization: 'authorized', cloudSyncSummary: null,
    configuration: {
      format: 'json', sources, sections: ['summary', 'apps', 'websites', 'trends', 'hourlyActivity'],
      dateRange: { startDay: '2026-07-10', endDay: '2026-07-10' }, includeExcludedTargets: false,
    },
    detailedUsage: [], digestLabel: '21:30', generatedAt: new Date('2026-07-10T12:00:00Z'),
    historyImportSummary: null, limitMinutes: 120, platform: 'ios', providerKind: 'native', targets,
  });
}

test('source combinations only contribute selected usage', () => {
  assert.equal(payload(['mac']).summary?.totalMinutes, 30);
  assert.equal(payload(['web']).summary?.totalMinutes, 20);
  assert.equal(payload(['mobile']).summary?.totalMinutes, 15);
  assert.equal(payload(['mac', 'mobile']).summary?.totalMinutes, 45);
  assert.equal(payload(['mac', 'web', 'mobile']).summary?.totalMinutes, 65);
});

test('mobile-only sections are omitted when mobile is not selected', () => {
  assert.equal(payload(['mac', 'web']).hourlyActivity, undefined);
  assert.equal(payload(['mac', 'web']).configuration.sections.includes('hourlyActivity'), false);
  assert.equal(payload(['mobile']).hourlyActivity?.[0].mobileMinutes, 5);
});

test('web exports do not double-count browser duration and domain breakdowns', () => {
  const browser: TrackedTarget = {
    id: 'safari', type: 'app', name: 'Safari', subtitle: '', icon: 'S', accent: '#000', enabled: true, minutes: 20,
    sourceMinutes: { mac: 0, web: 20, mobile: 0 }, iosBundleIdentifiers: ['com.apple.mobilesafari'],
  };
  const domain: TrackedTarget = {
    id: 'example', type: 'website', name: 'Example', subtitle: '', icon: 'E', accent: '#000', enabled: true, minutes: 12,
    sourceMinutes: { mac: 0, web: 12, mobile: 0 }, domains: ['example.com'],
  };
  const snapshot = createDailyUsageSnapshot('2026-07-10', [browser, domain], [], ['web'], 1);
  const result = buildUsageExportPayload({
    archive: { '2026-07-10': snapshot }, authorization: 'authorized', cloudSyncSummary: null,
    configuration: { format: 'json', sources: ['web'], sections: ['summary', 'apps', 'websites'], dateRange: { startDay: '2026-07-10', endDay: '2026-07-10' }, includeExcludedTargets: false },
    detailedUsage: [], digestLabel: '21:30', generatedAt: new Date('2026-07-10T12:00:00Z'), historyImportSummary: null,
    limitMinutes: 120, platform: 'ios', providerKind: 'native', targets: [browser, domain],
  });
  assert.equal(result.summary?.totalMinutes, 20);
  assert.equal(result.websites?.[0].minutes, 12);
});

test('date presets and custom date validation use inclusive calendar days', () => {
  assert.deepEqual(exportDateRangeForPreset('week', new Date(2026, 6, 10)), {
    startDay: '2026-07-04', endDay: '2026-07-10',
  });
  assert.equal(isValidExportDateRange({ startDay: '2026-07-01', endDay: '2026-07-10' }), true);
  assert.equal(isValidExportDateRange({ startDay: '2026-07-11', endDay: '2026-07-10' }), false);
  assert.equal(isValidExportDateRange({ startDay: '2026-02-31', endDay: '2026-03-01' }), false);
});

test('exports contain screen-time data without monetary fields', () => {
  const data = payload(['mac', 'web']);
  const json = renderUsageExport(data, 'json');
  assert.match(json, /"sources": \[/);
  assert.doesNotMatch(json, /cost|currency|hourlyValue/i);
  assert.match(renderUsageExport(data, 'csv'), /# Applications/);
  assert.match(renderUsageExport(data, 'yaml'), /^schema:/);
  assert.match(renderUsageExport(data, 'markdown'), /^# time\.md Usage Export/);
  assert.match(renderUsageExport(data, 'obsidian'), /^---\nschema:/);
});
