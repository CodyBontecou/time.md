# time.md Mobile — Exhaustive Feature Inventory

Read-only exploration of `/Users/codybontecou/dev/time.md/mobile` (Expo 53 / React Native 0.79 companion app for the time.md Mac screen-time tracker). Branding is "time.md"; the native module/package name `ScrollCostScreenTime` / `timemd-mobile` is legacy-internal. Local-first by default; optional encrypted CloudKit sync on iOS; Android code retained as a deferred prototype.

## 1. App Shell & Navigation

| Feature | Description | Key files |
| --- | --- | --- |
| Single-screen tabbed app | No react-navigation; one `MainApp` component switches content by `activeTab` state inside a `ScrollView`, with a custom bottom tab bar. | `mobile/App.tsx` |
| Tabs | Five tabs: **Overview**, **Activity**, **Data**, **Export**, **Settings** (`AppTab` type). Accessibility roles: tablist/tab with selected state. | `mobile/src/components/BottomTabBar.tsx` |
| Dev-only integration gate | In `__DEV__` builds, a deep link (`timemd://integration-test/run?runId=…&cloudKit=…`) swaps the whole UI for a privacy-redacted diagnostics screen that runs native probes and writes `timemd-integration-result.json` to the app container. Release builds render `MainApp` directly. | `mobile/App.tsx` (top-level export), `mobile/src/integration/DeviceIntegrationGate.tsx` |
| Settings persistence & hydration | All settings/targets/archive persist to AsyncStorage key `timemd.mobile.settings.v4` (with v1–v3 + `scrollcost.settings.v1` legacy fallback; legacy plaintext Worker credentials deliberately not migrated). Day rollover resets per-day usage (`targetsForCurrentDay`). | `mobile/App.tsx` (`PersistedSettings`, `hydrateSettings`) |

## 2. Screens / Tabs

### 2.1 Overview
| Feature | Description | Key files |
| --- | --- | --- |
| Dashboard filters | Range: Day/Week/Month/Year. Source attribution toggles: All, Mac, Web, iOS. Selecting a single source after "all" collapses to it; web-focused views reveal all observed domains. | `mobile/src/components/DashboardFilters.tsx`, `mobile/src/domain/usageFilters.ts` (`aggregateFilteredUsage`) |
| Hero budget card | Filtered total, daily-budget progress bar ("X left" / "over"), projected-today stat, coverage bar for non-day ranges (covered vs expected days), status badge (Demo Data / Live Apple Devices / iOS Limited / Permission Needed / Enable Access / Unavailable), motivational quote box. | `mobile/App.tsx` (hero card JSX), `mobile/src/domain/time.ts` (`dailyProjection`, `formatDuration`) |
| Visual overview | SVG charts via react-native-svg: adaptive trend line (hourly for day, daily otherwise) with gradient area + peak marker, app/site distribution donut, ranked horizontal usage bars, hourly activity map (24-hour minutes computed from detailed DeviceActivity records clipped to day boundaries). Metric cards row. | `mobile/src/components/UsageVisualizations.tsx`, hourly computation in `mobile/App.tsx` (`hourlyMinutesFromDetailedUsage`) |
| Source-aware archive | Local ~370-day rolling archive of `DailyUsageSnapshot`s (per-day targets + source minutes + hourly minutes); older aggregate-only history surfaces under All Sources as `__legacy-unattributed-history`. | `mobile/src/domain/usageFilters.ts` (`createDailyUsageSnapshot`, `withUsageSnapshot`, `sanitizeUsageArchive`), `mobile/App.tsx` (`withDailyTotal`, `usageArchive` state) |

### 2.2 Activity
| Feature | Description | Key files |
| --- | --- | --- |
| App usage list | Ranked rows with icon, duration bar, per-source badges (Mac/Web/iOS minutes), include/exclude Toggle controlling dashboard totals and digest. Discovery-first: every app reported by Screen Time appears automatically (no hardcoded social list). | `mobile/App.tsx` (`TargetRow`, `mergeDeviceUsage`), `mobile/src/types/index.ts` (`TrackedTarget`) |
| Website activity list | Same row UI for domains; browser-app duration is the authoritative Web total, domain rows are breakdown-only and become the fallback total only when no recognizable browser duration exists (prevents double-counting). Observed-but-excluded websites show "observed here, excluded from All Sources". | `mobile/src/domain/usageFilters.ts` (`isBrowserTarget`, `attributeBrowserMinutesToWeb`, `sourceMinutesForTarget`), `mobile/App.tsx` |
| Browser history import | Document picker accepts CSV, JSON (incl. Google Takeout `time_usec`), HTML bookmarks/history, plain text. Timestamped visits count only for the selected day; timestamp-less URLs count as 1-minute visits. Auto-discovers every valid domain and merges as `historyMinutes`. | `mobile/src/services/browserHistory/importer.ts`, `parser.ts`, `types.ts`; import flow in `mobile/App.tsx` (`handleImportBrowserHistory`) |

### 2.3 Data (sync hub)
| Feature | Description | Key files |
| --- | --- | --- |
| iCloud Sync card (iOS only) | Optional encrypted sync through private CloudKit container `iCloud.com.bontecou.time.md`. "Automatic iCloud Sync" toggle (persisted), manual **Check iCloud** / **Push Today** / **Pull iCloud** buttons, summary stats (account status, pulled time/snapshots, last push record). Expo Go shows "local-only mode" notice. | `mobile/App.tsx` (Data tab JSX, `autoSyncICloud`, `buildICloudDailySnapshot`, `iCloudMinutesByTarget`, `mergeICloudTargets`), `mobile/src/services/iCloudSync/index.ts` |
| Automatic iCloud exchange | When enabled + native provider authorized: pushes today's local snapshot then fetches remote snapshots every 5 min (45 s throttle on foreground), merging other devices' entries (skipping own `sourceDeviceId`) into `remoteMinutes` with mac/web/mobile source attribution. | `mobile/App.tsx`, `mobile/src/services/dailySnapshots/index.ts` (shared schema helpers) |

### 2.4 Export
| Feature | Description | Key files |
| --- | --- | --- |
| Export workspace | Mode presets (general/extensive/custom), range presets (today/week/month/year/custom with YYYY-MM-DD validation), source combination selector (Mac/Web/iOS), section presets: `summary`, `apps`, `websites`, `trends`, `hourlyActivity`, `rawScreenTime`, plus include-excluded-targets flag. Formats: JSON, CSV, YAML, Markdown, Obsidian. Writes to `FileSystem.documentDirectory` (`timemd-export-<range>-<timestamp>.<ext>`) and opens the iOS Share sheet. Live `getDetailedUsage` read when range includes today and rawScreenTime selected. Warns when raw iOS rows omitted due to limited permission. | `mobile/src/components/ExportView.tsx`, `mobile/src/domain/exports.ts` (`buildUsageExportPayload`, `renderUsageExport`, `exportDateRangeForPreset`, etc.), `mobile/App.tsx` (`handleExportScreenTimeData`) |

### 2.5 Settings
| Feature | Description | Key files |
| --- | --- | --- |
| Daily budget & digest time | Free-text numeric fields (hours; HH:MM clamped via `parseDigestTime`, default 21:30). | `mobile/App.tsx` |
| Daily digest scheduling | Native path first (`provider.scheduleDailyDigest` — returns false on iOS today), falling back to expo-notifications repeating local notification with current total minutes baked in; Android creates a `daily-digest` channel. **Send Preview** fires an immediate test notification. Legacy scheduled digests are cancelled on settings-version migration. | `mobile/src/services/notifications.ts`, `mobile/App.tsx` (`handleScheduleDigest`, `handleSendPreview`) |
| Native connector info card | Static capability matrix: iOS FamilyControls + DeviceActivityData (iOS 26.4+), Android UsageStatsManager + alarm receiver, iCloud CloudKit sync, website attribution paths. | `mobile/App.tsx` (`ConnectorRow`) |

## 3. Screen Time Bridge (native module)

Module: `modules/scrollcost-screen-time` (Expo autolinked via `app.plugin.js`; `expo-module.config.json` registers `ScrollCostScreenTimeModule` for apple + android).

### 3.1 iOS (`modules/scrollcost-screen-time/ios/ScrollCostScreenTimeModule.swift`)
| Capability | Details |
| --- | --- |
| Authorization | `AuthorizationCenter.requestAuthorization(for: .individual)`; maps `.approvedWithDataAccess → authorized`, `.approved → authorizedLimited`, denied/notDetermined/unavailable. `openSettings` deep-links to app settings. |
| Aggregate daily usage | `getDailyUsage(startMs, endMs)` — requires **iOS 26.4+** and `.approvedWithDataAccess`; iterates `DeviceActivityData.activityData(filteredBy:.daily, using:.live)`; aggregates per-bundle-id durations and per-web-domain durations; attributes each record to `mac` or `mobile` from `data.device.model` (Share Across Devices support). Returns `targetId` like `app:ios:<bundleId>` / `web:<domain>`, `rawMilliseconds`, `sourceMinutes`. |
| Detailed/hourly usage | `getDetailedUsage` — hourly segments with per-application records (category, device name/model, start/end ms, pickups, notifications) and per-webDomain records. Feeds the Overview hourly map and export `rawScreenTime` section. |
| Entitlements | Family Controls, Family Controls (App + Website Usage), iCloud/CloudKit added by the module's config plugin (`app.plugin.js`); signing note: all must be present in profile. |
| Digest limitation | `scheduleDailyDigest` always returns `false` — dynamic background digests require a `DeviceActivityMonitor` extension (not yet built); iOS falls back to expo-notifications. |
| CloudKit bridge | Same module exposes `getICloudAccountStatus`, `pushCloudKitDailySnapshot`, `fetchCloudKitDailySnapshots`, and DEBUG-only `runCloudKitIntegrationTest`. Record type `TimeMdDailyUsageSnapshot` in custom zone `TimeMdSync`; only routing fields (`localDay` queryable, `sourceDeviceId`, `sourcePlatform`, `schema*`, `generatedAt`) are plaintext — payload goes in `encryptedValues["payloadJSON"]`. Upsert idempotent by record name `daily_<localDay>_<deviceId>`. |

### 3.2 Android (deferred prototype)
Files: `android/src/main/java/tech/isolated/scrollcost/screentime/{ScrollCostScreenTimeModule.kt, UsageStatsReader.kt, DailyDigestScheduler.kt, DailyDigestReceiver.kt, BootReceiver.kt}`.
| Capability | Details |
| --- | --- |
| UsageStats reads | `getDailyUsage` uses UsageStatsManager foreground events (excludes self); `requestAuthorization` routes to Usage Access settings; gated by `PACKAGE_USAGE_STATS` AppOps. |
| Digest scheduling | AlarmManager-based `DailyDigestScheduler` + receivers, re-armed after reboot (`RECEIVE_BOOT_COMPLETED`); computes live totals at fire time. Not part of MVP UX. |
| Crypto | AES-GCM `encryptCrossPlatformSnapshot`/`decryptCrossPlatformSnapshot` for the encrypted Mac↔Android relay protocol. |
| Status | Present in source but disabled/deferred; not exposed as an MVP feature (per README). |

### 3.3 JS provider layer
| Piece | Description | Key files |
| --- | --- | --- |
| Provider selection | `getScreenTimeProvider()` returns the native provider if `requireNativeModule('ScrollCostScreenTime')` resolves, else the mock — so Expo Go automatically gets demo data. | `mobile/src/services/screenTime/index.ts`, `nativeProvider.ts` |
| Native provider | Converts day range to ms epoch, resolves bundle-id-only display names through the App Store lookup resolver before returning usage; passes tracked target groups to native digest scheduling; exports `readNativeScreenTimeForIntegration` (diagnostics path that deliberately bypasses name resolution/caching). | `mobile/src/services/screenTime/nativeProvider.ts` |
| Mock provider | Seeded deterministic demo data (Safari/Messages/Notes/HN) varying by day-of-month, with mock detailed records starting 9 AM; reports `authorized` always. | `mobile/src/services/screenTime/mockProvider.ts` |
| App-name resolver | Offline dictionary of known Apple/first-party bundle IDs; otherwise queries Apple's public iTunes lookup API (batches of 20, 5 s timeout) sending only the identifier — never durations; results cached on-device 30 days (`timemd.mobile.ios-app-names.v1`). | `mobile/src/services/screenTime/appNameResolver.ts` |

## 4. Sync / Integration with the Mac app

| Channel | Description | Key files |
| --- | --- | --- |
| Private CloudKit sync (primary, production) | Shared container `iCloud.com.bontecou.time.md`, record type `TimeMdDailyUsageSnapshot`, encrypted `payloadJSON` field, schema `tech.isolated.timemd.cloudkit.daily-usage.v1`. Mobile pushes its own daily totals and pulls Mac (and other-device) snapshots; matching to existing targets via metadataHash/bundle-id/domain heuristics, else creates `icloud:app:*` / `icloud:website:*` remote-only targets. Requires Advanced Data Protection recommendation; dev schema deploy steps documented. | `mobile/src/services/iCloudSync/index.ts`, Swift CloudKit section, `mobile/App.tsx` iCloud functions |
| Legacy plaintext Worker/D1 sync (reference only) | REST client against the Cloudflare Worker: `POST /v1/sync-tokens` (token creation to paste into Mac tracker/Chrome extension) and `GET /v1/usage/daily?date=` returning per-target totals with `ios/macos/chrome/manual` source split. Handlers still exist in App.tsx (`pullCloudUsage`, auto-pull loop every 2 min when configured) but no settings UI renders them anymore; credentials never migrated from v≤3 storage. | `mobile/src/services/sync/client.ts`, `index.ts`, `mobile/cloudflare/src/index.ts` (Worker endpoints `/health`, `/v1/sync-tokens`, `/v1/usage/daily` GET/POST over D1) |
| Encrypted cross-platform (Mac↔Android) relay protocol | QR pairing (`timemd://sync-pair?data=<base64url JSON>` carrying apiURL/spaceId/pairingToken/keyVersion/AES-256-GCM key), envelope schema `tech.isolated.timemd.encrypted-daily-snapshot.v1` (A256GCM, nonce+ciphertext, AAD binding), HTTPS-only endpoint enforcement (dev LAN HTTP exception), SecureStore config persistence. **UI components exist but are not wired into App.tsx** — deferred with Android. | `mobile/src/services/crossPlatformSync/protocol.ts`, `index.ts`, `mobile/src/components/CrossPlatformSyncCard.tsx`, `PairingScanner.tsx` |

## 5. Mock vs Native data modes

| Mode | Trigger | Behavior |
| --- | --- | --- |
| Native | Dev/prod build where the autolinked module loads | Real FamilyControls auth flow, real DeviceActivityData reads, real CloudKit; status badge reflects actual authorization. |
| Mock (Expo Go / simulator fallback) | Module unavailable | `mockScreenTimeProvider`: deterministic demo apps/sites, `authorized` always, status badge "Demo Data"; observed sources forced to mobile+web; iCloud controls report unavailable. |

Mode selection lives entirely in `mobile/src/services/screenTime/index.ts` (`createNativeScreenTimeProvider() ?? mockScreenTimeProvider`).

## 6. Notifications

| Feature | Description | Key files |
| --- | --- | --- |
| End-of-day digest | Repeating daily local notification at configured time; body includes formatted total of included minutes. Permission request helper; Android channel creation; cancels-all before rescheduling. | `mobile/src/services/notifications.ts` |
| Preview notification | Immediate test digest ("time.md preview"). | same |
| InfoPlist string | `NSUserNotificationsUsageDescription` in `app.json`; Android `POST_NOTIFICATIONS` permission. | `mobile/app.json` |
| Native dynamic digests | iOS pending behind a future `DeviceActivityMonitor` extension; Android alarm scheduler implemented but deferred. | Swift module + Kotlin `DailyDigestScheduler.kt`/`DailyDigestReceiver.kt`/`BootReceiver.kt` |

## 7. Widgets

None. No WidgetKit extension, no `WidgetBundle`, no Home-Screen widget targets anywhere in `mobile/modules/` or `app.json`. The only planned extension mentioned is a future `DeviceActivityMonitor` (notifications, not a widget).

## 8. E2E / Physical-device test coverage

Host-driven harness (not unit tests; deliberately excluded from CI). Debug-builds only (`__DEV__`).

| Area | What it validates | Key files |
| --- | --- | --- |
| Deep-link harness | `timemd://integration-test/run?runId=…&expectedIdentifier=…&cloudKit=1` triggers diagnostics; checks aggregate structure, detailed-record structure/boundary tolerance (±1 s), expected-probe presence or inconclusive-empty reads; writes redacted result JSON to Documents. | `mobile/src/integration/DeviceIntegrationGate.tsx`, `deviceIntegration.ts` (+ `.test.ts`) |
| iOS runner | Launches app via `xcrun devicectl … --payload-url`, polls/pulls result file from the app container, exit codes 0 pass / 1 fail / 2 inconclusive / 124 timeout; `--skip-cloudkit` option. | `mobile/e2e/device/run-ios.sh`, `README.md` |
| Android runner | Metro preflight, `adb reverse`, grants `GET_USAGE_STATS`, launches resolved Settings activity for N seconds as deterministic probe, expects Settings package in aggregate + range-clipped usage; restores prior state. | `mobile/e2e/device/run-android.sh` |
| Result validator | Enforces exact result schema (`tech.isolated.timemd.device-integration.v1`), allowed keys, run-id/platform match, ≥2 checks, sanitized codes — privacy contract (no names/domains/durations/device IDs/record names). | `mobile/e2e/device/validate-result.mjs` |
| CloudKit integration probe | DEBUG-only synthetic round trip: account availability, encrypted-field write/read equality, query-by-localDay (with pagination + retries), idempotent upsert, cleanup delete; returns booleans/error codes only. | Swift `runCloudKitIntegrationTest`, `mobile/src/services/iCloudSync/index.ts` (`runICloudIntegrationTest`) |
| JS unit tests (node `tsx --test`) | `deviceIntegration.test.ts`, `appNameResolver.test.ts`, `crossPlatformSync/protocol.test.ts`, `dailySnapshots/index.test.ts`, `domain/exports.test.ts`, `domain/usageFilters.test.ts`. | `npm test` script in `mobile/package.json` |

## 9. Build tooling / plugins

| Item | Purpose | Key files |
| --- | --- | --- |
| `with-ios-debug-bundle-fallback` | Embeds a fallback `main.jsbundle` for physical-device Debug builds to avoid "No script URL provided" crash without Metro; opt-out via `SCROLLCOST_EMBED_DEBUG_BUNDLE=0`. Patches AppDelegate + Xcode bundle phase. | `mobile/plugins/with-ios-debug-bundle-fallback.js` |
| `with-fmt-xcode-26-workaround` | Pins RN `fmt` 11.0.2 pod to C++17 for Xcode 26 compatibility (remove after RN upgrades to fmt ≥12.1.0). | `mobile/plugins/with-fmt-xcode-26-workaround.js` |
| Module config plugin | Adds iOS entitlements (Family Controls ×2, iCloud container) and Android permissions (`PACKAGE_USAGE_STATS`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`). | `mobile/modules/scrollcost-screen-time/app.plugin.js` |
| Expo config | Bundle ids `com.bontecou.time.md.mobile` (iOS) / `com.bontecou.timemd.mobile` (Android); scheme `timemd`; camera permission text for pairing QR; `extra.timeMdCloudKitContainer`. Plugins: expo-notifications, expo-camera, custom module plugin, both fixups, expo-secure-store. | `mobile/app.json` |
| Theme | Vercel Geist-inspired design tokens (colors/radius/spacing/typography) shared across components. | `mobile/src/theme/geist.ts` |

## 10. Legacy clients (reference only, not MVP)

| Item | Description | Key files |
| --- | --- | --- |
| Cloudflare Worker + D1 | Plaintext relay API backing the legacy sync client (`/health`, `/v1/sync-tokens`, `/v1/usage/daily`). Kept for reference; not migrated into the encrypted protocol. Wrangler scripts under `cf:*` npm tasks. | `mobile/cloudflare/src/index.ts`, `wrangler.toml`, `migrations/0001_initial.sql`, `README.md` |
| macOS tracker | Standalone SwiftPM foreground-app tracker agent with install/uninstall launch-agent scripts. | `mobile/clients/macos-tracker/` |
| Chrome extension | Manifest V3 active-domain tracker feeding the legacy Worker. | `mobile/clients/chrome-extension/` |

## 11. Observations / residual notes

- `CrossPlatformSyncCard.tsx` and `PairingScanner.tsx` are fully implemented but **unreferenced** from `App.tsx` — consistent with the documented Android deferral; dead UI surface today.
- Legacy Worker-sync handlers (`handleCreateSyncToken`, `handlePullCloudUsage`, auto-pull effect keyed on `cloudConfigured`) remain in `App.tsx`, but no UI sets `syncApiUrl`/`syncToken` anymore (settings hydration intentionally drops v≤3 credentials), so this path is effectively unreachable from the UI.
- iOS native digest is a stub (`return false`); the Expo local-notification fallback bakes the minute total at schedule time rather than recomputing at fire time.
- Exact app/domain durations require iOS 26.4+ with full `.approvedWithDataAccess`; older/limited grants yield empty native reads (mock-like empty dashboards, not errors).
- No widgets, no iPad-specific layout beyond `supportsTablet`, portrait-locked, light mode only.

---

## Acceptance Report

```acceptance-report
{
  "criteriaSatisfied": [
    {
      "id": "criterion-1",
      "status": "satisfied",
      "evidence": "Structured markdown feature inventory written to the authoritative output path with concrete file paths for every feature (screens/tabs, Screen Time bridge, CloudKit sync, mock/native modes, notifications, e2e coverage, widgets-none finding, plugins, legacy clients)"
    }
  ],
  "changedFiles": [],
  "testsAddedOrUpdated": [],
  "commandsRun": [
    {
      "command": "find/wc/grep/cat over mobile/src, mobile/modules, mobile/plugins, mobile/cloudflare, mobile/e2e, App.tsx, package.json, app.json",
      "result": "passed",
      "summary": "All listed directories explored; ~6800 LOC across key sources inspected directly"
    }
  ],
  "validationOutput": [
    "Read-only exploration task; artifact written to subagent outputs path; no repo files modified"
  ],
  "residualRisks": [
    "Swift/Kotlin native behavior verified by source reading only; no build or runtime execution performed",
    "CrossPlatformSyncCard/PairingScanner appear unwired from App.tsx (dead code consistent with Android deferral) — inferred from grep, not runtime-verified"
  ],
  "noStagedFiles": true,
  "diffSummary": "No repository changes; new inventory artifact at outputs/a53d0b7d.../mobile.md",
  "reviewFindings": [
    "no blockers"
  ],
  "manualNotes": "Inventory covers 5 tabs, iOS DeviceActivityData bridge (iOS 26.4+, approvedWithDataAccess), CloudKit encrypted-snapshot sync (container iCloud.com.bontecou.time.md), legacy Worker/D1 sync remnants, deferred encrypted Android relay protocol, mock-vs-native provider selection, notifications, absence of widgets, and physical-device e2e harness areas."
}
```
