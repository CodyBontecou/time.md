import assert from 'node:assert/strict';
import test from 'node:test';
import {
  overallDeviceIntegrationStatus,
  parseDeviceIntegrationRequest,
  validateScreenTimeUsage,
} from './deviceIntegration';

const day = {
  startMs: Date.parse('2026-07-13T00:00:00.000Z'),
  endMs: Date.parse('2026-07-14T00:00:00.000Z'),
};

test('accepts only the debug integration deep-link shape', () => {
  assert.deepEqual(
    parseDeviceIntegrationRequest('timemd://integration-test/run?runId=run-123&expectedIdentifier=com.android.settings&cloudKit=1'),
    {
      runId: 'run-123',
      expectedIdentifier: 'com.android.settings',
      testCloudKit: true,
    },
  );
  assert.equal(parseDeviceIntegrationRequest('https://integration-test/run?runId=run-123'), null);
  assert.equal(parseDeviceIntegrationRequest('timemd://integration-test/run?runId=contains%20spaces'), null);
  assert.equal(parseDeviceIntegrationRequest('timemd://integration-test/other?runId=run-123'), null);
});

test('validates aggregate and detailed native usage without recording private values', () => {
  const checks = validateScreenTimeUsage([
    {
      targetId: 'app:android:com.android.settings',
      type: 'app',
      identifier: 'com.android.settings',
      name: 'Settings',
      minutes: 1,
      rawMilliseconds: 70_000,
      source: 'device',
      sourceMinutes: { mobile: 70_000 / 60_000 },
    },
  ], [
    {
      kind: 'application',
      identifier: 'com.android.settings',
      startMs: day.startMs + 1_000,
      endMs: day.startMs + 71_000,
      durationMs: 70_000,
      minutes: 1,
    },
  ], day, 'com.android.settings');

  assert.equal(overallDeviceIntegrationStatus(checks), 'pass');
  assert.deepEqual(checks.map((check) => check.id), [
    'screenTime.aggregateStructure',
    'screenTime.detailStructure',
    'screenTime.expectedAggregateProbe',
    'screenTime.expectedDetailedProbe',
  ]);
  assert.equal(JSON.stringify(checks).includes('com.android.settings'), false);
});

test('fails malformed native records and a missing deterministic probe', () => {
  const checks = validateScreenTimeUsage([
    {
      targetId: '',
      type: 'app',
      identifier: 'com.example.invalid',
      name: 'Invalid',
      minutes: -1,
      source: 'device',
    },
  ], [
    {
      kind: 'application',
      identifier: 'com.example.invalid',
      startMs: day.startMs - 10_000,
      endMs: day.startMs,
      durationMs: 10_000,
      minutes: 0,
    },
  ], day, 'com.android.settings');

  assert.equal(overallDeviceIntegrationStatus(checks), 'fail');
  assert.equal(checks.find((check) => check.id === 'screenTime.aggregateStructure')?.status, 'fail');
  assert.equal(checks.find((check) => check.id === 'screenTime.detailStructure')?.status, 'fail');
  assert.equal(checks.find((check) => check.id === 'screenTime.expectedAggregateProbe')?.status, 'fail');
  assert.equal(checks.find((check) => check.id === 'screenTime.expectedDetailedProbe')?.status, 'fail');
});

test('marks an authorized but empty device read as inconclusive', () => {
  const checks = validateScreenTimeUsage([], [], day);
  assert.equal(overallDeviceIntegrationStatus(checks), 'inconclusive');
  assert.equal(checks.at(-1)?.code, 'empty');
});
