import assert from 'node:assert/strict';
import test from 'node:test';
import { buildAndroidDailySnapshot, parseDailySnapshot } from './index';
import type { ScreenTimeProvider } from '../screenTime/types';

const provider: ScreenTimeProvider = {
  kind: 'native',
  async getAuthorizationStatus() { return 'authorized'; },
  async requestAuthorization() { return 'authorized'; },
  async getDailyUsage() {
    return [
      {
        targetId: 'app:android:com.example.editor',
        type: 'app',
        identifier: 'com.example.editor',
        name: 'Editor',
        minutes: 3,
        rawMilliseconds: 180_000,
        source: 'device',
      },
      {
        targetId: 'app:android:com.android.chrome',
        type: 'app',
        identifier: 'com.android.chrome',
        name: 'Chrome',
        minutes: 1,
        rawMilliseconds: 60_000,
        source: 'device',
      },
    ];
  },
  async getDetailedUsage() {
    return [{
      kind: 'application',
      identifier: 'com.example.editor',
      displayName: 'Editor',
      startMs: Date.parse('2026-07-14T10:00:00.000Z'),
      endMs: Date.parse('2026-07-14T10:02:00.000Z'),
      durationMs: 120_000,
      minutes: 2,
    }];
  },
};

test('builds deterministic Android session and aggregate entries from native-only data', async () => {
  const date = new Date('2026-07-14T12:00:00.000Z');
  const first = await buildAndroidDailySnapshot(provider, date, 'android-device-1');
  const second = await buildAndroidDailySnapshot(provider, date, 'android-device-1');

  assert.deepEqual(first.entries.map((entry) => entry.id), second.entries.map((entry) => entry.id));
  assert.equal(first.entries.length, 3);
  assert.equal(first.entries.find((entry) => entry.appName === 'com.android.chrome')?.streamType, 'app_usage');
  assert.equal(first.entries.reduce((sum, entry) => sum + entry.durationSeconds, 0), 240);
  assert.equal(first.entries.some((entry) => entry.metadataHash?.includes('remote')), false);
});

test('rejects duplicate or out-of-day entries in a decrypted snapshot', () => {
  const entry = {
    id: 'same',
    sourceDeviceId: 'macos-device-1',
    sourcePlatform: 'macOS',
    streamType: 'app_usage',
    appName: 'com.example.App',
    startTime: '2026-07-14T10:00:00.000Z',
    durationSeconds: 60,
  };
  const snapshot = {
    schema: 'tech.isolated.timemd.cloudkit.daily-usage.v1',
    schemaVersion: 1,
    app: 'time.md',
    generatedAt: '2026-07-14T10:00:00.000Z',
    localDay: '2026-07-14',
    sourceDeviceId: 'macos-device-1',
    sourcePlatform: 'macOS',
  };
  assert.throws(() => parseDailySnapshot({ ...snapshot, entries: [entry, entry] }), /invalid/i);
  assert.throws(() => parseDailySnapshot({
    ...snapshot,
    entries: [{ ...entry, startTime: '2026-08-14T10:00:00.000Z' }],
  }), /invalid/i);
});
