# Physical-device integration tests

These tests exercise the real Expo native module instead of Expo Go’s mock provider.
They validate:

- iOS `FamilyControls` authorization and iOS 26.4+ live `DeviceActivityData` reads.
- Android `UsageStatsManager` authorization, aggregate reads, and range-clipped sessions.
- The iOS private CloudKit account, custom zone, `localDay` query index, encrypted field round trip, idempotent upsert, and cleanup.

The harness is available only when React Native's `__DEV__` flag is enabled. A release build ignores the integration-test deep link and opens the normal app.

## Privacy model

The app reads native usage only long enough to validate structural invariants. Diagnostic reads bypass the production iOS app-name resolver, so observed identifiers are not sent to the App Store lookup endpoint or cached. The report contains check IDs, PASS/FAIL/INCONCLUSIVE states, and sanitized error codes. It never stores or prints app names, bundle/package identifiers, domains, usage durations, device IDs, CloudKit record names, or payloads.

CloudKit uses a unique synthetic record and synthetic `localDay`, both prefixed with `integration`. The native probe deletes the record on both success and failure paths. Run these checks with dedicated test devices/accounts whenever possible.

## Build prerequisites

Install dependencies and produce a signed Debug development build:

```bash
cd mobile
npm ci
npx expo prebuild
```

The Expo config includes a narrow Xcode 26 compatibility workaround that keeps only the React Native `fmt` 11.0.2 pod on C++17. Remove `plugins/with-fmt-xcode-26-workaround.js` after upgrading to a React Native version that uses `fmt` 12.1.0 or newer.

### iOS

A physical device is required for acceptance testing. Before running:

1. Use iOS 26.4 or newer with Screen Time enabled and some recent activity.
2. Sign with a profile containing Family Controls, Family Controls App and Website Usage, CloudKit, and `iCloud.com.bontecou.time.md`.
3. Sign into iCloud on the device.
4. In the development CloudKit schema, deploy `TimeMdDailyUsageSnapshot` and make `localDay` queryable.
5. Open the normal app once and grant full Screen Time data access. `authorizedLimited` is not sufficient.
6. Install a Debug build, for example:

```bash
npx expo run:ios --device '<device name or UDID>' --configuration Debug
```

Run the test:

```bash
npm run device:test:ios -- --device '<device name or UDID>'
```

Use `--skip-cloudkit` to test Screen Time alone. You can also set `IOS_UDID` and omit `--device`.

### Android

Install a Debug build on an unlocked device with USB debugging enabled. Keep Metro running while the test executes:

```bash
npx expo run:android --device '<adb serial>' --variant debug
# Keep the Expo/Metro process above running, or start it separately with npm run start.
npm run device:test:android -- --device '<adb serial>'
```

The runner verifies Metro, temporarily adds `adb reverse tcp:8081 tcp:8081` when needed, grants `GET_USAGE_STATS`, launches the device's resolved `android.settings.SETTINGS` activity for 20 seconds as a deterministic foreground probe, then launches time.md. The dynamically resolved Settings package must appear in both aggregate and range-clipped detailed usage. The prior app-op mode and reverse mapping are restored on exit. Use `--skip-metro-check` only with a custom Debug build that embeds its JS bundle. Override the probe duration with `--probe-seconds N` or `ANDROID_PROBE_SECONDS=N`.

## Results and exit codes

Redacted JSON results are written under `${TMPDIR:-/tmp}/timemd-device-integration/`.

- `0`: all requested checks passed.
- `1`: a check failed or the result schema/privacy contract was invalid.
- `2`: native reads succeeded but returned no iOS usage, so the result is inconclusive.
- `124`: the host timed out waiting for the app.

Do not treat simulators as acceptance evidence. They are useful only for confirming that the diagnostic screen and deep-link routing render correctly. These tests are intentionally excluded from GitHub-hosted CI because they require signed builds, private accounts, interactive permissions, and tethered physical devices.
