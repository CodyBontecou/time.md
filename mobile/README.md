# time.md mobile

iOS companion for **time.md**. It provides screen-time visibility, management, private CloudKit sync, and portable data exports while the direct-distributed macOS app remains the full-fidelity desktop source of truth.

This package lives at `mobile/` in the [time.md monorepo](https://github.com/CodyBontecou/time.md). Run the commands below from this directory, or prefix them with `npm --prefix mobile` from the repository root.

The app is local-first by default. Optional iCloud sync on iOS exchanges encrypted daily snapshots with the time.md Mac app through the user's private CloudKit database. Android code remains in the repository as a deferred prototype and is not part of the MVP.

## Run

```bash
npm ci
npm run start
```

From the monorepo root, the equivalent command is `npm run mobile:start` after `npm ci --prefix mobile`.

Expo Go uses the mock provider because custom native modules are not loaded there. To test real screen-time reads or iCloud sync, create a development build:

```bash
npx expo prebuild
npx expo run:ios
```

For iOS physical-device Debug builds, the app embeds a fallback JS bundle by default. This prevents the common React Native crash `No script URL provided` when the app is launched without Metro running. If you want the normal Metro-only Debug behavior, build with `SCROLLCOST_EMBED_DEBUG_BUNDLE=0` for now; the env name is kept for backwards compatibility with the existing Expo plugin.

## Physical-device integration tests

Debug builds include a privacy-redacted test harness for real iOS Screen Time and private CloudKit behavior. The host runners create deterministic probes where possible, retrieve a sanitized JSON result from the app container, and return a nonzero exit code for failures or inconclusive reads.

```bash
npm run device:test:ios -- --device '<iPhone name or UDID>'
```

Physical-device prerequisites, signing requirements, privacy guarantees, and result semantics are documented in [`e2e/device/README.md`](e2e/device/README.md). Expo Go and simulator mock data are not acceptance evidence for these native integrations.

## What is implemented

- Daily dashboard focused on tracked screen time, daily budgets, projections, and source coverage
- Mac-inspired visual overview with adaptive trend, app/site distribution donut, ranked usage bars, and a detailed hourly activity map
- Dashboard filters for Day, Week, Month, and Year plus All, Mac, Web, and iOS source attribution; Web-focused views reveal all observed domains, while website toggles control the deduplicated All Sources total and digest
- A local 370-day source-aware archive; older aggregate-only history remains available in All Sources while detailed historical views fill as days are synced
- Discovery-first app and website tracking: every application reported by iOS Screen Time appears automatically, with no predetermined social-app list; when iOS only exposes a bundle identifier, the app resolves its public App Store name through Apple's lookup API and caches it on-device for 30 days
- Daily screen-time budget and notification-time settings
- Duration-only end-of-day screen-time digest scheduling
- Native screen-time provider selection with mock fallback for Expo Go
- Browser history import for CSV, JSON, HTML, and text exports, with automatic domain discovery and per-visit time estimation
- iOS `FamilyControls` authorization and iOS 26.4+ `DeviceActivityData` reads when Screen Time data access is granted, with Mac and mobile activity attributed separately
- Dedicated iOS export workspace with custom date ranges, Mac/Web/iOS source combinations, section presets, and JSON, CSV, YAML, Markdown, or Obsidian output
- Optional iOS CloudKit sync that pushes/pulls encrypted daily `time.md` snapshots via `iCloud.com.bontecou.time.md`
- Legacy plaintext Cloudflare Worker + D1 code remains in `cloudflare/` and `clients/` for reference only and is not migrated into the production encrypted protocol

## Native screen-time module

The native module lives in `modules/scrollcost-screen-time` and is autolinked by Expo prebuild. The package/module name is still legacy-internal; user-facing branding is `time.md`.

- **Android prototype (deferred):** UsageStats, alarm, and encrypted-transport experiments remain in source for future development but are not exposed as an MVP feature.
- **iOS:** adds Family Controls, Family Controls App and Website Usage, and iCloud/CloudKit entitlements. Exact app/domain durations require iOS 26.4+ with Screen Time data access (`approvedWithDataAccess`). DeviceActivity records are attributed to Mac or Mobile from Apple's device model metadata. If DeviceActivity withholds an app's display name, only its bundle identifier is sent to Apple's public App Store lookup endpoint; usage durations are never included, and successful names plus lookup misses are cached on-device for 30 days. Dynamic background digest notifications on iOS still require adding a `DeviceActivityMonitor` extension; until then, iOS falls back to the Expo local notification path.
- **Websites:** Browser-app durations from Safari, Arc, Chrome, Firefox, Edge, Brave, Opera, DuckDuckGo, Orion, Vivaldi, and Zen are attributed to Web regardless of whether they ran on Mac or mobile. iOS DeviceActivity can additionally discover domain breakdowns when available, and Mac/Chrome web sessions arrive through configured sync. Explicit browser-history imports discover every valid domain. Browser-app duration is the authoritative Web total; domain rows are an optional breakdown and only become the fallback total when no recognizable browser duration exists, preventing double-counting.
- **iCloud sync:** after the user enables Automatic iCloud Sync on iOS, the mobile app can push today's local app/domain totals and pull Mac snapshots from CloudKit. Sensitive payloads are written to CloudKit encrypted fields. For strongest end-to-end protection, users should enable Advanced Data Protection for iCloud.

## Optional iCloud sync

Both apps use the shared private CloudKit container:

```text
iCloud.com.bontecou.time.md
```

The shared record type is:

```text
TimeMdDailyUsageSnapshot
```

Only coarse routing fields such as `localDay`, `sourceDeviceId`, and `sourcePlatform` are normal CloudKit fields. The full daily usage payload is stored as encrypted `payloadJSON`.

Required Apple setup:

1. Enable iCloud + CloudKit for the Mac app identifier and the iOS app identifier.
2. Add both apps to the `iCloud.com.bontecou.time.md` container.
3. In the development CloudKit schema, create `TimeMdDailyUsageSnapshot` and mark `localDay` as queryable.
4. Deploy the record type and queryable index to the production environment before TestFlight or release builds use it.
5. Use provisioning profiles that include the CloudKit capability.
6. Build a real iOS development/production build; Expo Go cannot load the native CloudKit bridge.

## Deferred Android work

The Android UsageStats and encrypted Mac ↔ Android transport implementations remain in source as future design work. Their UI, automatic scheduler, relay endpoint, and production Worker are disabled for the macOS/Web/iOS MVP. See [`../docs/cross-platform-sync.md`](../docs/cross-platform-sync.md) for the retained protocol notes.

## Legacy Cloudflare prototype

The older Worker/D1 prototype is still present:

- `cloudflare/` — Worker API backed by D1.
- `clients/macos-tracker/` — standalone SwiftPM foreground-app tracker.
- `clients/chrome-extension/` — Manifest V3 active-domain tracker.

This path is useful for non-Apple experiments, but it is not the recommended default for the `time.md` brand because the main product promise is local-first with optional user-owned iCloud sync.

## Browser history import

Use **Browser History → Import Browser History** in the app. Supported inputs:

- JSON arrays or Google Takeout-style objects with `url`, `title`, `time_usec`, `timestamp`, `date`, or duration fields
- CSV files with URL/date/duration columns
- HTML bookmark/history exports containing links
- Plain text files with URLs

If timestamps are present, only today’s visits are counted. If no timestamps are present, each matched URL is treated as a one-minute visit.

## Important iOS signing note

Family Controls, Family Controls App and Website Usage, and CloudKit must all be present in the App ID/provisioning profile used to sign the app. If iOS only grants limited Screen Time permission, reinstall the rebuilt app or revoke the old Screen Time approval before requesting access again.
