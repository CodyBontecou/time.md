import assert from 'node:assert/strict';
import test from 'node:test';
import { authenticatedData, parsePairingCode } from './protocol';

function pairingCode(payload: unknown): string {
  const encoded = Buffer.from(JSON.stringify(payload), 'utf8')
    .toString('base64url');
  return `timemd://sync-pair?data=${encoded}`;
}

test('parses the Mac pairing bundle without changing secrets', () => {
  const encryptionKey = Buffer.alloc(32, 7).toString('base64url');
  const bundle = parsePairingCode(pairingCode({
    schema: 'tech.isolated.timemd.pairing.v1',
    version: 1,
    apiURL: 'https://sync.timemd.app',
    spaceId: 'space_abcdefghijklmnopqrstuvwxyz',
    pairingToken: 'pair_abcdefghijklmnopqrstuvwxyz0123456789',
    keyVersion: 1,
    encryptionKey,
  }));

  assert.equal(bundle.apiURL, 'https://sync.timemd.app');
  assert.equal(bundle.encryptionKey, encryptionKey);
  assert.equal(bundle.pairingToken, 'pair_abcdefghijklmnopqrstuvwxyz0123456789');
});

test('rejects insecure production pairing endpoints', () => {
  assert.throws(() => parsePairingCode(pairingCode({
    schema: 'tech.isolated.timemd.pairing.v1',
    version: 1,
    apiURL: 'http://example.com',
    spaceId: 'space_abcdefghijklmnopqrstuvwxyz',
    pairingToken: 'pair_abcdefghijklmnopqrstuvwxyz0123456789',
    keyVersion: 1,
    encryptionKey: Buffer.alloc(32, 3).toString('base64url'),
  })), /HTTPS endpoint/);
});

test('AAD format matches the Swift implementation', () => {
  assert.equal(
    authenticatedData('space-1', 'android-1', 'android', '2026-07-14', 1),
    [
      'tech.isolated.timemd.encrypted-daily-snapshot.v1',
      '1',
      'space-1',
      'android-1',
      'android',
      '2026-07-14',
      '1',
      'A256GCM',
    ].join('\n'),
  );
});
