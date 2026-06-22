# time.md vNext Architecture

## Product thesis

time.md vNext is a local-first macOS telemetry workspace for understanding how a device is used. The app should make the raw data easy to inspect, query, export, and build on with CLIs/coding agents. Cloud services are limited to entitlement/license checks and app updates; screen time, browser usage, keyboard input, cursor activity, and exports stay on the user's Mac.

## Distribution and entitlement

- Direct distribution from the website/GitHub releases; not App Store distributed and not sandboxed by default.
- One-week free trial.
- One-time paid license: **$19.99 USD**.
- Stripe Checkout handles payment on the website; the app receives/verifies an activation token/license through the existing entitlement service.
- Stripe secret/restricted keys stay server-side only. The app never embeds Stripe keys and never receives card details.
- Sparkle remains the preferred self-update mechanism.

## Architectural shape

```text
┌────────────────────┐       ┌────────────────────┐
│ time.md.app         │       │ timemd CLI          │
│ SwiftUI dashboard   │       │ query/export/config │
│ menu bar/settings   │       └─────────┬──────────┘
└─────────┬──────────┘                 │
          │                            │
          │ shared Swift core           │
          ▼                            ▼
┌──────────────────────────────────────────────────┐
│ TimeMdCore                                       │
│ - event models                                   │
│ - tracking configuration                         │
│ - privacy/consent policy                         │
│ - SQLite storage                                 │
│ - export/reporting pipelines                     │
│ - collector runtime interfaces                   │
└───────────────────────┬──────────────────────────┘
                        │
                        ▼
┌──────────────────────────────────────────────────┐
│ timemd-agent                                     │
│ headless background tracker / LaunchAgent        │
│ owns high-volume collectors and scheduled export │
└──────────────────────────────────────────────────┘
```

The current app can host the first version of the shared core while we migrate. The end state should split reusable code into a Swift package or a dedicated shared target consumed by the app, agent, CLI, and tests.

## Runtime components

### `time.md.app`

Responsibilities:

- onboarding and permission education
- license/trial activation UI
- dashboard and menu bar UI
- tracking configuration editor
- privacy controls, denylist editor, pause/resume controls
- manual export UI
- install/uninstall LaunchAgent and CLI helpers

The app should be able to quit while `timemd-agent` keeps running if the user opted into continuous background tracking.

### `timemd-agent`

Responsibilities:

- start at login when enabled
- own collectors that need long-running processes/event taps
- write directly to the local SQLite store
- respect pause state, privacy policy, power policy, and entitlement state
- run scheduled exports
- expose lightweight local IPC for status/config reloads

Initial implementation can run collectors in the app process, but APIs should be designed so moving them into `timemd-agent` does not change storage or export code.

A first headless implementation now exists as a native `timemd-agent` tool target embedded beside `timemd-mcp` in the app bundle. It shares the vNext runtime, SQLite raw event store, app-focus collector, browser-history collector, and input/cursor collector. It supports:

```bash
timemd-agent run
timemd-agent once --seconds 10
timemd-agent status
timemd-agent pause --minutes 30
timemd-agent resume
timemd-agent reload
timemd-agent install
timemd-agent uninstall
```

`install` writes `~/Library/LaunchAgents/com.bontecou.time.md.agent.plist` and loads it into the current user's `gui/$UID` launchd domain. Continuous background tracking is still opt-in because the LaunchAgent is only installed when the user or app asks for it, and individual collector modes remain governed by `tracking-config.json`. The Settings screen now exposes install/start/stop/uninstall controls plus agent heartbeat freshness and a config-reload action through the bundled agent binary.

Shared pause state is persisted as `pause-state.json` in the managed vNext directory and is honored by app-hosted and agent-hosted runtimes. UI Settings, the menu bar, `timemd-agent pause/resume`, and the legacy hotkey write the same state so any host can pause or resume collection without a network service.

Agent IPC is intentionally file-based and inspectable: `agent-control.json` stores the latest local command request (currently configuration reload), and `agent-heartbeat.json` stores PID, freshness, collectors, database path, LaunchAgent context, and reload metadata. A running agent polls for `reloadConfiguration` and exits gracefully after stopping collectors/export runner; launchd restarts it with fresh configuration when installed with `KeepAlive`.

### `timemd` CLI

Responsibilities:

- query raw events and normalized summaries
- run exports manually
- inspect configuration and permission status
- pause/resume tracking
- print machine-readable JSON/JSONL by default for coding agents

## Data model

Use SQLite as canonical storage because it supports large local datasets, indexes, fast dashboard queries, WAL concurrency, and transparent user inspection.

Recommended layout:

- `timemd.db`
  - `timemd_events`: append-only raw event stream
  - `timemd_rollup_event_facts`: materialized summary-relevant event facts
  - `timemd_rollup_app_focus_intervals`: completed app-focus intervals with extracted app identity/duration fields
  - `timemd_rollup_browser_visits`: normalized browser visit facts
  - `timemd_rollup_input_events`: extracted keystroke/cursor/scroll counters
  - `timemd_rollup_metadata`: freshness markers for raw-event count/max insertion time
  - `consent_events`: explicit opt-ins/opt-outs and privacy warnings accepted
  - `export_runs`: audit trail for manual/scheduled exports
  - `schema_migrations`: migration bookkeeping

The vNext foundation keeps the raw JSON event stream as canonical truth, then rebuilds local materialized rollup tables when summary-relevant raw events change. This keeps the database transparent and repairable while avoiding repeated JSON decoding for dashboard, CLI, and MCP summary queries.

## Collection sources

| Source | Initial native approach | Permission | Notes |
| --- | --- | --- | --- |
| App usage | `NSWorkspace` activation notifications, sleep/wake/session notifications | none for frontmost app; Accessibility for deeper window data | Store bundle id, app name, path, PID, active interval, optional active window title. |
| Background app snapshot | periodic `NSWorkspace.runningApplications` snapshots | optional | Configurable; clearly marked as background/non-frontmost data. |
| Browser usage | browser history DBs + active browser/window/title polling where available | Full Disk Access; Automation/Accessibility where used | Support Safari, Chrome, Arc, Firefox, Brave in MVP. Extension is explicitly later/non-MVP. |
| Cursor | `CGEvent` tap | Accessibility/Input Monitoring | Configurable heatmap/click/full-trail levels and battery-aware sampling. |
| Keystrokes | `CGEvent` tap | Accessibility/Input Monitoring | Raw characters are off by default and require explicit extra consent. Secure Input and denylist are enforced. |
| Power | IOKit/ProcessInfo | none | Records local `powerState` diagnostics and reduces/pauses high-volume input/cursor tracking on battery, Low Power Mode, or serious thermal pressure. |
| Permission status | `AXIsProcessTrusted`, `IOHIDCheckAccess`, local LaunchAgent/status files | none | Agent-hosted diagnostic events record Accessibility/Input Monitoring/Full Disk Access availability where macOS exposes status. |

## Privacy and transparency rules

- All collection levels are configurable.
- Raw keystroke content is a separate opt-in from key-code/count tracking.
- Secure Input suppresses typed character persistence.
- Default denylist includes password managers/keychain/security apps and is evaluated case-insensitively across bundle IDs, app-name substrings, and executable-path substrings.
- User denylist supports bundle IDs, app-name substrings, executable-path substrings, domains, URL substrings, and sensitive title substrings.
- Sensitive window/browser titles (for example password, token, API key, recovery-key, or verification-code prompts) are redacted before persistence while retaining app/domain-level aggregates when possible.
- Input/cursor collectors keep a live frontmost-app privacy decision and drop buffered high-volume events when a denylisted app becomes active, reducing risk that keystrokes from password managers or security tools are persisted after an app switch.
- Private/incognito browsing should be detected and suppressed where the browser/platform exposes it. If not detectable, document the limitation.
- Pause/resume must be available from UI, menu bar, CLI, and global hotkey.
- Every event carries privacy annotations describing whether content was redacted, secure input was active, or exclusion policies were applied.
- Permission status changes are recorded as local `permissionState` diagnostic events so the dashboard/CLI can explain missing data without guessing.

## Storage and export

Canonical store:

- default: `~/Library/Application Support/time.md/vnext/timemd.db`
- user-selectable data directory during onboarding
- SQLite WAL enabled
- batched writes for high-volume input/cursor streams

Exports:

- manual and scheduled
- full raw event stream or filtered views
- CSV, JSON, JSONL, YAML, Markdown, Obsidian Markdown/frontmatter, SQLite dump
- configurable destination and cadence: hourly/daily/weekly/custom interval

Initial vNext raw-event exports are implemented in `TimeMdEventExporter` and are available through the bundled headless tool:

```bash
timemd-agent export --format jsonl --format csv --destination ~/Desktop/time-md-export
timemd-agent export --formats json,jsonl,csv,yaml,markdown,obsidian,sqlite --limit 100000
```

The daemon starts `TimeMdScheduledExportRunner` alongside collectors; when `tracking-config.json` enables scheduled exports, it writes local files and records an aggregate `exportRun` event.

The Settings screen now includes a vNext local telemetry editor backed by `TimeMdTrackingConfigurationStore`. It exposes storage selection, collector modes/detail levels, browser selection, explicit raw-keystroke warning acknowledgement, privacy denylists (bundle IDs, app names, executable paths, domains, URL substrings, sensitive title substrings), performance toggles, scheduled export formats/cadence/destination, manual raw-event export, and runtime/agent restart actions. Raw character capture is gated by `rawContentConsentGranted`; the event tap falls back to key-code capture if config requests raw characters without that explicit acknowledgement.

## Dashboard/query adapter

`TimeMdEventSummaryService` is the dashboard-facing adapter over the vNext event stream. SQLite stores now answer through materialized rollup tables (`timemd_rollup_*`) that are automatically marked stale on append/replacement and rebuilt from canonical `timemd_events` before summary reads. Alternate stores can still use the raw-event fallback. The service also exposes completed app-focus intervals from rollups so UI/CLI clients can build timelines without re-decoding raw JSON.

The Overview dashboard now attempts to render its primary cards, timeline, and top-app list from `TimeMdVNextOverviewAdapter` when the active filters are representable by vNext app-focus data, and falls back to the legacy normalized database when vNext has no local events or the filter requires not-yet-migrated category/advanced-time semantics. The “vNext Local Stream” panel remains as a transparent raw-stream diagnostic while migration continues.

The Details timeline now uses `TimeMdVNextDetailsAdapter` under the same representability rules. It maps vNext app-focus intervals into the existing `DetailsScreenData` model, including timeline sessions, total/unique app stats, app filter chips, context-switch buckets, and top app transitions. The screen labels whether it is reading from `vNext SQLite` or the legacy normalized database.

The Reports screen now uses `TimeMdVNextReportAdapter` when filters can be represented by app-focus intervals. It maps rollup-backed intervals into `ReportScreenData`, including top apps, category totals using local category mappings, daily trend bars, weekday averages, previous-period totals, and peak-hour statistics. Unsupported category/advanced filters still fall back to the legacy normalized database until those semantics are ported into vNext.

The Trends chart now uses `TimeMdVNextTrendAdapter` for representable filters. Day views split intervals across hourly buckets for total/hourly app breakdowns; longer ranges split intervals across day boundaries, preserve top-N stacked app series with an `Other` bucket, and emit zero rows for continuity. The screen also labels `vNext SQLite` vs legacy data.

Calendar month and week views now use `TimeMdVNextCalendarAdapter` before falling back to legacy queries. Month data derives daily totals and top-N daily app entries from vNext intervals; week data derives per-day hourly app buckets and clipped raw sessions so timeline blocks preserve actual start/end times, including intervals that cross midnight.

Web History now uses `TimeMdVNextWebHistoryAdapter` before falling back to direct browser database reads. The adapter reads browser visit rollups, maps them into the existing timeline/domain/activity models, preserves browser/source filtering, search, domain drill-down pages, daily/hourly visit counts, and labels the screen as `vNext SQLite` when vNext data is available.

The headless tool exposes this adapter as machine-readable JSON:

```bash
timemd-agent summary --since 7d --until 2026-06-21T12:00:00Z --source-channel agent --limit 100000
timemd-agent app-intervals --since 1d --source-channel agent --limit 1000
timemd-agent rebuild-rollups
timemd-mcp vnext-summary --since 7d --source-channel agent --limit 100000
```

MCP also exposes this as `get_vnext_summary` for coding-agent queries. It reads fresh `vn.timemd_rollup_*` tables when available and falls back to the raw `vn.timemd_events` path for older or stale-rollup databases.

## Tests and verification

Initial regression coverage lives in `time.mdRegressionTests/VNextCoreTests.swift` and exercises the vNext SQLite raw event store, event filtering/replacement, materialized summary rollup rebuilds after replacement, exporter formats plus `exportRun` audit events, scheduled export cadence helpers, raw-keystroke consent fallback, power-policy decisions and power-state payloads, permission-state event payloads, shared pause state persistence, agent control/heartbeat persistence, the dashboard-ready usage summary adapter, rollup-backed app-focus intervals and browser visits, and the Overview/Details/Reports/Trends/Calendar/Web History screen vNext adapters. Targeted verification:

```bash
xcodebuild -scheme time.md -destination 'platform=macOS' -only-testing:time.mdRegressionTests/VNextCoreTests test
xcodebuild -scheme timemd-agent -destination 'platform=macOS' build
timemd-agent summary --since 1d --limit 20
timemd-mcp vnext-summary --since 1d --limit 20
```

## Power/performance policy

High-volume streams are controlled by policy:

- cursor heatmap sampling interval
- full cursor trail only when explicitly enabled
- batched writes
- bounded per-collector memory buffers
- `TimeMdPowerMonitorCollector` records local `powerState` snapshots at startup and when power/thermal state changes
- `TimeMdInputEventCollector` applies `TimeMdPerformancePolicyConfiguration.effectiveHighVolumeTrackingPolicy`:
  - battery power multiplies cursor sampling intervals by `batterySamplingIntervalMultiplier` (default `4×`)
  - Low Power Mode pauses high-volume input/cursor collection by default; if pause is disabled it multiplies sampling intervals by `lowPowerSamplingIntervalMultiplier` (default `8×`)
  - serious/critical thermal pressure also uses the low-power sampling multiplier

## MVP sequence

1. Land shared vNext event/config/storage/runtime foundation while keeping current app intact.
2. Wire the existing app process to the new store for app-focus sessions first. ✅ Initial app-hosted collector landed.
3. Add browser history ingestion for Safari, Chrome, Arc, Firefox, Brave. ✅ Initial app-hosted history collector landed.
4. Add vNext input/cursor collector behind explicit consent and use the new privacy annotations. ✅ Initial opt-in event-tap collector landed, off by default.
5. Add CLI query/export over the vNext database. ✅ Initial raw-event CLI query support landed via `get_vnext_events`; `timemd-agent export` now writes raw-event files.
6. Add LaunchAgent-backed `timemd-agent` and move long-running collectors out of the UI process. ✅ Initial target + install/uninstall commands landed.
7. Add scheduled export runner and UI. ✅ Headless scheduled runner landed; initial app-side vNext config/export UI landed.

## Intentional non-MVP

- Browser extension based tab-focus tracking.
- Cloud sync/accounts.
- App Store sandbox distribution.
- Cross-device aggregation.
