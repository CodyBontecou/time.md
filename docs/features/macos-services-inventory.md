# time.md — Native macOS App Service/Model Layer Feature Inventory

Read-only exploration of `/Users/codybontecou/dev/time.md`, scoped to `time.md/Data/`, `time.md/Blocking/`, `time.md/Export/`, `time.md/Sync/`, `time.md/Shared/`, plus `Info.plist`, `time.md/time.md.entitlements`, and `time.md.xcodeproj/project.pbxproj`.

## Project overview

- Product: local-first macOS screen-time analytics app ("one-time paid screen time analytics app for macOS", per `README.md`).
- App target: `com.bontecou.time.md` (`time.md.xcodeproj/project.pbxproj`, MARKETING_VERSION 3.0.7, deployment target macOS 14.0, Swift 5). Other targets: `com.bontecou.time.md.cli` (`timemd` CLI tool), `com.bontecou.time.md.SafariExtension` (app extension, entitlements `browser-extension/safari/SafariWebExtension.entitlements`), `com.bontecou.timemd.RegressionTests`.
- Entitlements (`time.md/time.md.entitlements`): `com.apple.security.network.server` (loopback server), iCloud container `iCloud.com.bontecou.time.md` with CloudKit service.
- `Info.plist`: Sparkle auto-update (`SUFeedURL https://timemd.app/appcast.xml`, EdDSA key), activation/trial URLs, `timemd://` URL scheme, and permission usage descriptions for Accessibility, AppleEvents, and Input Monitoring.
- Data roots (canonical): `~/Library/Application Support/time.md/` containing `screentime.db` (usage), `input-tracking.db`, `web-history.db`, `blocking` rules DB, `herdr-telemetry/events.ndjson`, `screen-time-snapshot.json`. Path helper: `HistoryStore.applicationSupportDirectory()` in `time.md/Data/HistoryStore.swift`; `realHomeDirectory()` used across services so app/CLI/helper agree on the root.

---

## 1. knowledgeC.db ingestion (legacy/normalized-store support)

- **Status:** No active Swift code in this repo reads Apple's `knowledgeC.db` directly anymore. The only references are comments (`time.md/Data/ScreenTimeDataService.swift:1645,2570`, `time.md/Data/ActiveAppTracker.swift:8`) and docs (`README.md`, `docs/PRIVACY.md`, CHANGELOG "Full Disk Access integration for knowledgeC.db").
- **What exists instead:** The normalized `usage` table schema retains KnowledgeC-era columns — `stream_type` (`'app_usage'`/`'media_usage'` defaults), `metadata_hash`, `source_timestamp` — defined in `time.md/Data/HistoryStore.swift` (`ensureSchema`). Rows with non-direct `metadata_hash` values are treated as KnowledgeC-derived history.
- **Overlap-aware dedup:** `SQLiteScreenTimeDataService.normalizedFilter(...)` (`time.md/Data/ScreenTimeDataService.swift` ~line 2540+) excludes a KnowledgeC row when a `direct_observation` row (metadata_hash = `'direct_observation'`) for the same app overlaps it in time; non-overlapping KnowledgeC history remains visible. Hourly rollups (`usage_hourly_app_rollups`, `usage_rollup_meta` with key `hourly_app_backfilled_v2`) intentionally bypass rollups whenever direct observations or browser-domain fallback rows exist.
- **CLI visibility:** `timemd/Handlers.swift` documents direct-vs-knowledgeC precedence and exposes `metadata_hash` provenance diagnostics (`timemd/Tools.swift`).

Key files: `time.md/Data/ScreenTimeDataService.swift`, `time.md/Data/HistoryStore.swift`, `timemd/Handlers.swift`.

## 2. Direct screen-time tracking & analytics data service

| Capability | What it does | Key files |
|---|---|---|
| ActiveAppTracker | Singleton observing NSWorkspace app-activation + sleep/wake/session notifications; writes finalized foreground sessions (≥2 s minimum, filters Cmd-Tab fly-throughs) directly into `screentime.db.usage`; publishes `ActiveAppTracker.didRecordSessionNotification`; exposes thread-safe `CurrentAppSnapshot` (bundle ID, secure-input flag, screen-active) consumed by InputEventTracker | `time.md/Data/ActiveAppTracker.swift` |
| HistoryStore | Schema owner for `screentime.db` (usage table with sync/provenance columns incl. `sync_transport`, `source_platform`, `source_local_day`, `source_entry_id`), `input-tracking.db`, `web-history.db`; migration helpers (e.g., tagging pre-column imported rows as cloudkit transport); env override `TIMEMD_WEB_HISTORY_DB_PATH` | `time.md/Data/HistoryStore.swift` |
| SQLiteScreenTimeDataService | Read/query layer over screentime.db: dashboard summary, trends, heatmaps, sessions, category aggregation, insights, context switches, app transitions, weekday averages, raw sessions, overview payloads; SQL filter building (categories, heatmap cells, time-of-day, usage sources Web>Device precedence); DB resolution/validation incl. `SCREENTIME_DB_PATH` override gated by `TIMEMD_ALLOW_SCREENTIME_DB_PATH=1`; temp-copy strategy for live DB reads | `time.md/Data/ScreenTimeDataService.swift` |
| Input-tracking queries | Extension on the data service reading live `input-tracking.db` (top typed words/keys, cursor heatmap bins, typing intensity, raw events export) with key-code label mapping (`KeyCodeLabels`) | `time.md/Data/ScreenTimeDataService+InputTracking.swift` |
| Analytics models | macOS-specific models (`HourlyAppUsage`, `HeatmapCellAppUsage`, `TodaySummary`, `PeriodSummary`, `LongestSession`, `ContextSwitchPoint`, `AppTransition`, `Insight`, `RawSession`, screen payload DTOs) | `time.md/Data/AnalyticsModels.swift` |

## 3. Browsing history collection & archive

| Capability | What it does | Key files |
|---|---|---|
| Browser source model | `BrowserSource`: All/Safari/Chrome/Firefox/Arc/Brave/Edge; visit/domain/page/trend DTOs (`BrowsingVisit`, `DomainSummary`, `PageSummary`, daily/hourly counts, composite payload) | `time.md/Data/BrowsingHistoryModels.swift` |
| BrowsingHistoryService | Reads each browser's native history DB by copying to a temp snapshot (Safari `~/Library/Safari/History.db`; Chromium-family History under Application Support; Firefox `places.sqlite` with profile scoring by recency/name); 60-second cached-copy reuse to avoid beachballing; supports full-text search, top domains, drill-down pages; archive-sync coordination | `time.md/Data/BrowsingHistoryService.swift` (2454 lines) |
| WebHistoryArchiveStore | Opt-in local archive copying browser visit rows into `web-history.db` so Web History survives source-browser history clears; queries/inserts/dedup; nothing leaves the Mac | `time.md/Data/WebHistoryArchiveStore.swift` |
| WebHistoryArchiveScheduler | Periodic background snapshots of recent visits at `DataSourceRefreshInterval.current` cadence (first run after ~30 s), posting `webHistoryArchiveDidChange` | `time.md/Data/WebHistoryArchiveStore.swift` (`WebHistoryArchiveScheduler`) |
| Collection-mode settings | `WebHistoryCollectionSettings.isExtensionOnly` toggles extension-fed-only collection (UserDefaults `webHistoryExtensionOnlyEnabled` or env `TIMEMD_EXTENSION_ONLY_BROWSER_HISTORY=1`); controls whether archive is queried and disables local favicon-cache reads | `time.md/Data/WebHistoryCollectionSettings.swift` |
| Website access events → blocking | Polls local browsing history every 15 s (configurable), dedupes via per-browser high-water marks (UserDefaults or in-memory store), resolves domain access events into BlockPolicyEngine; failures logged/swallowed so locked browser DBs don't break the app | `time.md/Data/WebsiteAccessEventSource.swift` |

## 4. Input tracking (keyboard/mouse)

| Capability | What it does | Key files |
|---|---|---|
| Tracking levels | `KeystrokeTrackingLevel`: off / activity / perKey / fullContent. `CursorTrackingLevel`: off / heatmap / heatmapAndClicks / fullTrail | `time.md/Data/InputTrackingLevels.swift` |
| Event capture | Opt-in global CGEvent tap (Accessibility + Input Monitoring required). Privacy contract: Secure Input Mode drops characters but keeps counts (`secure_input=1`); excluded bundle IDs (password managers) dropped entirely; ⌥⌘P pause hotkey (default 30 min); content capture gated behind separate `inputTrackingCaptureContent` flag (default false). Batches pending keystroke/mouse events into SQLite (flush interval 5 s per constant; doc comment says ~2 s) attributed to frontmost app via ActiveAppTracker snapshot | `time.md/Data/InputEventTracker.swift` |
| Aggregation | Background aggregator every 60 s turning raw `keystroke_events` → hourly `typed_words` and `mouse_events` → 32-px `cursor_heatmap_bins`, using id cursors in `input_tracking_meta`. Word privacy filters: >24 chars, digit+symbol mixes, hex-ish (16+ hex digits), Shannon entropy > 4 bits/char | `time.md/Data/InputAggregator.swift` |
| Retention/pruning | Deletes raw input events past retention (raw mouse 7 days, keystrokes 14 days; configurable via `inputTrackingRawRetentionDays`); aggregates preserved indefinitely; runs at launch + every 6 h | `time.md/Data/InputDataPruner.swift` |
| Shared input models | `CursorHeatmapBin`, `TypedWordRow`, `TypedKeyRow`, `IntensityPoint`, `ClickLocation`, `RawKeystrokeEvent`, `RawMouseEvent` | `time.md/Shared/Models/InputTrackingModels.swift` |

Permissions: gated by user-enabled setting + Accessibility/Input Monitoring grants; usage descriptions in `Info.plist` (`NSAccessibilityUsageDescription`, `NSInputMonitoringUsageDescription`). UI gating lives in `time.md/Features/Input/InputTrackingSettingsSection.swift` (outside scope but referenced).

## 5. App categorization & icons

| Capability | What it does | Key files |
|---|---|---|
| AppCategorizer | Auto-populates categories from each tracked bundle's `LSApplicationCategoryType` Info.plist key via NSWorkspace; skips already-mapped apps | `time.md/Data/AppCategorizer.swift` |
| CategoryMappingStore | SQLite persistence of app→category mappings (own table in Application Support DB); fetch/upsert used by categorizer, blocking resolvers, analytics | `time.md/Data/CategoryMappingStore.swift` |
| AppIconProvider | @MainActor NSWorkspace-backed resolution of bundle IDs → display names/icons, memory-cached for app lifetime | `time.md/Data/AppIconProvider.swift` |
| Shared analytics models | Cross-platform `AppUsageSummary`, `CategoryUsageSummary`, `FocusDay`, `DashboardSummary`, `TrendPoint`, `HeatmapCell`, `SessionBucket`, `TimeGranularity`, `UsageSource` (Web takes precedence over device across synced platforms), `FilterSnapshot`, `TimeOfDayRange` | `time.md/Shared/Models/SharedAnalyticsModels.swift` |

## 6. Block policy engine (exponential blocking)

| Capability | What it does | Key files |
|---|---|---|
| Policy engine | Pure coordinator: `handleAccess(BlockAccessEvent)` → decision (`ignored` / `allowedAndStartedCooldown` / `deniedActiveBlock`); exponential cooldown = base × multiplier^strikeCount; deterministic rule precedence (longest base cooldown wins); strike decay behaviors (reset vs decrement per elapsed interval); active-block enumeration; expired-block clearing that retains strike history | `time.md/Data/BlockPolicyEngine.swift` |
| Policy/rule/state models | `BlockTarget` (domain/app/category + website-path targets), `BlockRule`, `BlockPolicy` (base duration, multiplier, max duration, decay behavior/interval, enforcement mode), `BlockState` (per-normalized-target strikes/cooldown keyed independently of rule edits), `BlockAuditEvent`, validation errors, `BlockEnforcementMode` | `time.md/Data/BlockPolicyModels.swift` |
| Rule persistence | Dedicated SQLite DB separate from screentime.db ("intervention features cannot bloat or corrupt analytics"); rules, per-target state, audit events | `time.md/Data/BlockRuleStore.swift` |
| App-session event source | `AppBlockingSession` → `AppBlockingEventResolver` (direct app targets always; category targets added when mapping resolves) → `AppBlockingEventProcessor` (injectable, testable) → `AppBlockingEventDispatcher` bridging completed sessions into the policy engine with swallowed failures so analytics never breaks | `time.md/Data/AppBlockingEventSource.swift` |

## 7. Domain blocking enforcement (hosts/pf via privileged helper)

| Capability | What it does | Key files |
|---|---|---|
| DomainBlockEnforcer | Bridges pure policy state to the helper: reconciles full active-domain desired state on every pass (clears expired blocks first), enriches with recently observed subdomains (hosts has no wildcards, e.g. `reddit.com` rule covering `old.reddit.com`) | `time.md/Blocking/DomainBlockEnforcer.swift` |
| Rule compiler | Pure compiler producing `/etc/hosts` entries + pf anchor rules from `DomainBlockDesiredState`; hosts reconciler preserves unrelated lines; optional best-effort pf network layer using resolved addresses | `time.md/Blocking/DomainBlockRuleCompiler.swift` |
| Privileged helper client | One-time admin-approved install of a root LaunchDaemon (`/Library/LaunchDaemons/<label>.plist`); subsequent changes staged to Application Support state dir and applied by the daemon on trigger-file change (status polling with timeout); embedded shell script writes hosts entries, validates/loads pf anchor; explicit `DomainBlockUserConsent` payload for privileged ops; also `LocalDomainBlockHelperClient` (in-helper/elevated path-injectable impl) and `FakeDomainBlockHelperClient` for tests | `time.md/Blocking/DomainBlockHelperClient.swift` (927 lines) |
| Diagnostics | Coarse safety report: severity-ranked checks, managed-file snapshots of hosts/pf anchor state, policy-state store inspection | `time.md/Blocking/BlockingDiagnostics.swift` |
| Recovery | User-initiated conservative recovery: clear expired/active cooldown timestamps, remove helper-owned hosts/pf state, optionally uninstall LaunchDaemon — never deletes rule definitions/strike history | `time.md/Blocking/BlockingRecoveryService.swift` |

## 8. App blocking enforcement

| Capability | What it does | Key files |
|---|---|---|
| AppBlockEnforcer | Subscribes to active blocks; matches candidates by bundle ID/name/category (`AppBlockCategoryResolver`); enforcement actions hide/terminate via `NSRunningApplication` or activate blocker app; protected-app guard (won't terminate time.md/system); rate-limits repeat actions; audit-event logging; block notice presentation | `time.md/Blocking/AppBlockEnforcer.swift` (893 lines) |
| Notice UI | `AppBlockNoticeWindowPresenter`/`AppBlockNoticeWindowController` — borderless always-on-top window showing blocked app, blocked-until time, action copy | same file |
| Activation watcher | `AppBlockActivationWatcher` observes NSWorkspace activations and enforces on focus | same file |
| Browser path blocks | `BrowserPathBlockContext`/`BrowserPathBlockEnforcer` + `LiveBrowserURLController` enforce website-path targets (e.g., specific subreddit) inside browsers; requires AppleEvents permission (`NSAppleEventsUsageDescription`: "checks and redirects browser tabs only when needed to enforce website path blocks") | same file |

## 9. Browser-extension bridge & loopback server

| Capability | What it does | Key files |
|---|---|---|
| Loopback server | Minimal local HTTP endpoint `http://127.0.0.1:52781/v1/url-access` (Network.framework, bound to loopback only); POST-only; max request size (413); Host header must be loopback; Origin allowlist validates `chrome-extension://<32 a-p chars>`, `moz-extension://<UUID>`, `safari-web-extension://<UUID>`; ingestion-only — history can never be read back; CORS preflight handling | `time.md/Blocking/BrowserExtensionLoopbackServer.swift` |
| Bridge protocol | Native-messaging-style message codec: `BrowserExtensionURLAccessMessage` (type, eventId, url, title, browser, profile, tabId, frameId, occurredAt) with size/scheme validation; response carries action allow/block/ignored/invalid + targetDomain/blockedUntil/remainingSeconds/isPermanent — i.e., extensions get blocking verdicts back | `time.md/Blocking/BrowserExtensionBridge.swift` |
| Event processor | Actor validating one loopback request, durably archiving the visit (when extension collection enabled), then reusing the blocking-policy bridge; stale/non-current events archived without changing block state | `time.md/Blocking/BrowserExtensionEventProcessor.swift` |

Related Safari extension target + support: `browser-extension/safari/`, `time.md/App/SafariWebExtensionSupport.swift` (App layer, outside strict scope).

## 10. Herdr telemetry ingest

| Capability | What it does | Key files |
|---|---|---|
| Ingestor | Actor consuming append-only NDJSON at `~/Library/Application Support/time.md/herdr-telemetry/events.ndjson` with durable byte-offset resume (`HerdrTelemetryLastConsumedOffset`); parses event types e.g. `herdr.focus_interval.v1` (repo-root coding-agent focus intervals, agent/provider/model traces); import result stats (lines read, skipped, inserted events/focus intervals/trace summaries, bytes consumed) | `time.md/Data/HerdrTelemetryIngestor.swift` |
| Auto-importer | `HerdrTelemetryAutoImporter` DispatchSourceTimer: first run after 5 s then every 30 s while enabled (UserDefaults `HerdrTelemetryEnabled`; started from `time.md/App/time.mdApp.swift`) | `time.md/Data/HerdrTelemetryIngestor.swift` |
| Store | Own SQLite DB: event records, focus intervals, agent trace summaries; repo-focus, daily-focus, recent-trace summaries; dashboard aggregate `HerdrTelemetryDashboardData`; import dedup | `time.md/Data/HerdrTelemetryStore.swift` |

## 11. Export system

| Capability | What it does | Key files |
|---|---|---|
| Formats | `ExportFormat`: csv, json, yaml, markdown, obsidian (.md) | `time.md/Export/ExportCoordinator.swift` |
| Coordinator | `ExportCoordinator` builds section-filtered exports across all data sources (screen time + browsing history + input tracking), progress reporting, combined-export config, file writing; errors typed `ExportError` | `time.md/Export/ExportCoordinator.swift` (2847 lines) |
| Models/options | Versioned export schema marker; field catalog + selection; per-format options (`CSVExportOptions`, `JSONExportOptions`, `MarkdownExportOptions`, legacy `ObsidianExportOptions` kept for decoding — Obsidian now emits YAML payload in Markdown frontmatter); `ExportSection` enum: summary/apps/categories/trends/sessions/heatmap/raw_sessions/web_history/top_domains/context_switches/app_transitions/period_comparison/input_top_words/input_top_keys/input_cursor_heatmap/input_typing_intensity/input_raw_keystrokes/input_raw_mouse_events; timestamp formats; size/row estimation; `ExportProgress` | `time.md/Export/ExportModels.swift` (1637 lines) |
| Filter presets | Saved export filter configs: app filter modes, persisted time ranges (`TimeRangeConfig`), weekday selections; `ExportFilterPresetStore` persistence | `time.md/Export/ExportFilterPreset.swift` |
| Scheduled exports | Single user schedule polled every 60 s (15 s tolerance); fires when due since last successful run; missed runs (sleep/quit) caught up on launch/wake; "Run now" force path | `time.md/Export/ScheduledExportRunner.swift` |
| External API delivery | Delivery kinds localFolder vs externalAPI; methods POST/PUT/PATCH; body modes JSON envelope (filename/format/schema/content metadata) vs raw body; auth none/Bearer token/API-key header (customizable header name, default `X-API-Key`); custom headers with enable flags; credentials held in Keychain (`KeychainExternalAPIExportCredentialStore`); typed results/errors | `time.md/Export/ExternalAPIExportDelivery.swift` |
| ExportKit adapter | Thin adapter around the reusable ExportKit package: format descriptors, renderer registry for all five formats, path planning with collision suffixes, previews, writer, run orchestration; all time.md-specific shapes/filenames/copy stay app-side (`TimeMdExportRecord: ExportRecord`) | `time.md/Export/TimeMdExportKitAdapter.swift` |
| Auto-save writer | `ScreenTimeAutoSaveWriter` mirrors canonical screentime.db to `screen-time-snapshot.json` (365-day history) debounced 10 s after session-record notifications + periodic refresh timer (30 s initial delay); ensures DB exists at launch; follows last export format/section/date-range when enabled | `time.md/Data/ScreenTimeAutoSaveWriter.swift` |

## 12. iCloud CloudKit sync

| Capability | What it does | Key files |
|---|---|---|
| Sync service | Private CloudKit database of container `iCloud.com.bontecou.time.md`; custom zone `TimeMdSync`; record type `TimeMdDailyUsageSnapshot` (deterministic record names per device/day, sanitized components); ensure-zone, push today/any snapshot, fetch by local day; account-status reporting with human descriptions; encrypted payload stored in record field | `time.md/Sync/TimeMdCloudKitSyncService.swift` |
| Payload schema | `TimeMdCloudSyncDailySnapshot` (`tech.isolated.timemd.cloudkit.daily-usage.v1` v1): local day, source device/platform/app version, usage entries; shared verbatim between CloudKit and cross-platform relay transports (`TimeMdSyncTransport`: cloudkit/crossplatform) | `time.md/Sync/TimeMdCloudSyncModels.swift` |
| Snapshot builder | Builds today's snapshot by querying local screentime.db usage rows for the local-day range | `time.md/Sync/TimeMdCloudSyncSnapshotBuilder.swift` |
| Snapshot importer | Imports remote device-day snapshots; each snapshot fully replaces prior imported state for that device+day (empty snapshot meaningfully removes stale rows); skips own device; validation before insert | `time.md/Sync/TimeMdCloudSyncSnapshotImporter.swift` |
| Scheduler/settings/store | 5-minute-interval background loop with wake/sleep awareness (`TimeMdCloudSyncScheduler`); UserDefaults-backed toggle store (`TimeMdCloudSyncStore`); SwiftUI settings section | `time.md/Sync/TimeMdCloudSyncScheduler.swift`, `TimeMdCloudSyncStore.swift`, `TimeMdCloudSyncSettingsSection.swift` |

## 13. Cross-platform sync (Android pairing, crypto, scheduler)

| Capability | What it does | Key files |
|---|---|---|
| Crypto | AES-GCM (A256GCM): 32-byte keys, 12-byte nonce, 16-byte tag; 512 KB ciphertext cap; AAD binding spaceId/deviceId/platform/localDay/keyVersion; strict envelope validation on decrypt (schema/version/algorithm/platform allowlist macos/android, size caps, base64url) | `time.md/Sync/TimeMdCrossPlatformCrypto.swift` |
| Pairing | `TimeMdPairingBundle` (`tech.isolated.timemd.pairing.v1`): apiURL, spaceId, pairingToken, keyVersion, base64url 32-byte encryption key encoded as `timemd://sync-pair?data=<base64url>` deep link; QR rendering via CoreImage `CIFilter.qrCodeGenerator()` (correction level M) in `TimeMdPairingQRCodeView`; server-side space creation + pairing-token issuance | `time.md/Sync/TimeMdCrossPlatformSyncModels.swift`, `TimeMdPairingQRCodeView.swift`, `TimeMdCrossPlatformSyncService.swift` |
| Client | HTTPS client against a ciphertext-only relay (validated endpoints): createSpace, createPairingToken, listDevices, upload envelope, fetch envelopes, revokeDevice, deleteSpace; ephemeral URLSession configuration | `time.md/Sync/TimeMdCrossPlatformSyncClient.swift`, endpoint validation in `TimeMdCrossPlatformSyncModels.swift` (`TimeMdCrossPlatformEndpoint`) |
| Service/scheduler | Config assembly (credential store backed by Keychain: `KeychainTimeMdCrossPlatformCredentialStore`); encrypt→upload today + fetch/decrypt/import others' days; device management; disconnect wipes config/keys; scheduler loops every 5 minutes like CloudKit one; SwiftUI settings section | `time.md/Sync/TimeMdCrossPlatformSyncService.swift`, `TimeMdCrossPlatformSyncScheduler.swift`, `TimeMdCrossPlatformSyncStore.swift`, `TimeMdCrossPlatformSyncSettingsSection.swift`, `TimeMdCrossPlatformCredentialStore.swift` |
| Device identity | `DeviceInfo` (Mac representation used in snapshots/pairing) | `time.md/Shared/Models/DeviceInfo.swift` |

## 14. Favicons

- **WebsiteFaviconProvider** — actor, best-effort privacy-preserving lookup: memory cache → disk cache (Application Support) → local Chromium-family favicon caches (works even while domain actively blocked by helper) → direct fetch of common favicon URLs from the site; skipped entirely in extension-only collection mode. `time.md/Data/WebsiteFaviconProvider.swift`.

## 15. Notifications

- No `UNUserNotificationCenter` usage anywhere in the service/model layer — no system notification capability in these directories. All "notification" usage is internal `NotificationCenter`/`Notification.Name` coordination, e.g. `ActiveAppTracker.didRecordSessionNotification`, `webHistoryArchiveDidChange`, `webHistoryCollectionModeDidChange` (`time.md/Data/WebHistoryCollectionSettings.swift`), autosave triggers (`ScreenTimeAutoSaveWriter`), sync-scheduler change signals (`TimeMdCrossPlatformSyncStore`). Blocking surfaces feedback via its own notice window (`AppBlockNoticeWindowPresenter`) rather than OS notifications.

## 16. Permissions

| Permission | Where | Notes |
|---|---|---|
| Full Disk Access | Documented requirement (`README.md` §requirements, `docs/PRIVACY.md`) for browser history DB reads; legacy knowledgeC access | Not asserted in entitlements; enforced by macOS at file-access time; `BrowsingHistoryError.permissionDenied` surfaced by `BrowsingHistoryService` |
| Accessibility | `Info.plist` `NSAccessibilityUsageDescription` + `time.md/Data/InputEventTracker.swift` (CGEvent tap creation fails without it) | Required only for opt-in input tracking |
| Input Monitoring | `Info.plist` `NSInputMonitoringUsageDescription` | Same opt-in gating |
| AppleEvents (Automation) | `Info.plist` `NSAppleEventsUsageDescription` | Used by browser tab check/redirect for website path blocks (`BrowserPathBlockEnforcer`) |
| Network server | Entitlement `com.apple.security.network.server` (`time.md/time.md.entitlements`) | For the browser-extension loopback listener on 127.0.0.1 |
| iCloud/CloudKit | Entitlements `com.apple.developer.icloud-container-identifiers` = `iCloud.com.bontecou.time.md`, `icloud-services` = CloudKit | Private-database sync only |
| Admin authorization | Runtime consent flow (`DomainBlockUserConsent`, one-time LaunchDaemon install) | Only operation requiring elevation; not an entitlement |

## 17. Shared utilities

- **TimeFormatters** — duration/percentage/date formatting helpers: `time.md/Shared/Formatting/TimeFormatters.swift`.
- **Shared models** — cross-platform analytics + input-tracking DTOs reused by sync payloads and exports: `time.md/Shared/Models/SharedAnalyticsModels.swift`, `InputTrackingModels.swift`, `DeviceInfo.swift`.

---

### Residual risks / observations (read-only review notes)

- Docs (`README.md`, `docs/PRIVACY.md`) still advertise direct `knowledgeC.db` reading, but no Swift ingestion code exists in this repo; actual current sources are direct observation (NSWorkspace), browser-history copies, extension ingest, Herdr NDJSON, and sync imports. Documentation drift worth confirming with the owner.
- `README.md` describes `SCREENTIME_DB_PATH` as a "knowledgeC.db path override," which is misleading — it overrides the app's own normalized `screentime.db` (and is additionally gated by `TIMEMD_ALLOW_SCREENTIME_DB_PATH=1`).
- Input tracking uses a CGEventTap receiving real keystroke content when two opt-in flags are set; protections (Secure Input handling, excluded bundles, entropy filters, retention pruning) are present but are privacy-sensitive code paths deserving focused review.
- Domain blocking installs a root LaunchDaemon whose embedded shell script edits `/etc/hosts` and loads a pf anchor — high-blast-radius surface; mitigated by diagnostics/recovery services and staged-state design.
