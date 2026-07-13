import assert from 'node:assert/strict';
import test from 'node:test';
import {
  appStoreNamesFromLookupResponse,
  friendlyAppNameFromBundleIdentifier,
  isBundleIdentifierLabel,
  resolveIOSAppNames,
} from './appNameResolver';

test('extracts canonical App Store names by normalized bundle identifier', () => {
  const names = appStoreNamesFromLookupResponse({
    resultCount: 3,
    results: [
      { bundleId: 'com.google.ios.youtube', trackName: 'YouTube' },
      { bundleId: 'COM.HAMMERANDCHISEL.DISCORD', trackName: 'Discord' },
      { bundleId: 'com.invalid.missing-name' },
    ],
  });

  assert.equal(names.get('com.google.ios.youtube'), 'YouTube');
  assert.equal(names.get('com.hammerandchisel.discord'), 'Discord');
  assert.equal(names.has('com.invalid.missing-name'), false);
});

test('resolves known bundle identifiers without a network lookup', async () => {
  const names = await resolveIOSAppNames(['com.apple.MobileSMS', 'com.apple.mobilesafari']);
  assert.equal(names.get('com.apple.mobilesms'), 'Messages');
  assert.equal(names.get('com.apple.mobilesafari'), 'Safari');
});

test('extracts readable fallback names for private and sideloaded apps', () => {
  assert.equal(friendlyAppNameFromBundleIdentifier('com.mitchellh.ghostty'), 'Ghostty');
  assert.equal(friendlyAppNameFromBundleIdentifier('company.thebrowser.Browser'), 'Arc');
  assert.equal(friendlyAppNameFromBundleIdentifier('com.codybontecou.PocketPad.Mobile'), 'PocketPad');
  assert.equal(friendlyAppNameFromBundleIdentifier('tech.isolated.scrollcost'), 'time.md');
  assert.equal(friendlyAppNameFromBundleIdentifier('com.example.SuperCoolApp'), 'Super Cool App');
});

test('detects when Screen Time returned the bundle identifier as its label', () => {
  assert.equal(isBundleIdentifierLabel(undefined, 'com.google.ios.youtube'), true);
  assert.equal(isBundleIdentifierLabel('COM.GOOGLE.IOS.YOUTUBE', 'com.google.ios.youtube'), true);
  assert.equal(isBundleIdentifierLabel('YouTube', 'com.google.ios.youtube'), false);
});
