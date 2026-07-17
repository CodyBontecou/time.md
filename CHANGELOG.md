# Changelog

All notable changes to time.md will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Added a global Mac analytics source filter for Mac, Web, iOS, or any combination.

### Changed
- Added explicit sync provenance so imported Apple device-day snapshots replace cleanly without being echoed to another transport.
- Renamed the iCloud settings pane to Device Sync while preserving private CloudKit sync for Apple devices.

### Deferred
- Mac ↔ Android QR pairing and the ciphertext relay remain internal prototypes and are not enabled in the MVP.

## [3.0.7] - 2026-07-07

### Added
- Manual exports can now generate multiple selected formats in one run, including local files and external API deliveries.

### Changed
- Obsidian exports now write the standard YAML export payload entirely inside Markdown frontmatter, making the `.md` output easier to parse consistently.
- Improved export previews to show per-file output when multiple formats are selected.

## [3.0.6] - 2026-07-02

### Added
- Added website favicon rendering for website block rows in the Blocking view.

## [3.0.5] - 2026-07-02

### Added
- Added path-specific website blocks and browser tab redirection for supported browsers, so specific URLs such as subreddits can be blocked without blocking the whole domain.
- Added nested block grouping in the Blocking view to organize subdomains and paths beneath their main domain.
- Added a Stripe beta promotion code helper script.

### Changed
- Improved domain/path matching across browser-extension and history-driven blocking, while keeping path rules out of system-wide helper enforcement.
- Reduced background work from input tracking, input pruning, browser-history prefetching, and Herdr telemetry startup.
- Renamed the bundled helper target and product to `timemd`; running it with no arguments now prints CLI help.
- Expanded CLI documentation with install, SQL, data-path, and coding-agent usage guidance.
- Bundled agent-agnostic `SKILL.md` guides inside the app at `Contents/Resources/skills` and surfaced their path in CLI Access settings.

### Removed
- Removed the bundled MCP server and MCP integration settings in favor of a first-class `timemd` CLI.

## [3.0.4] - 2026-06-30

### Fixed
- Fresh unauthenticated launches now show the full onboarding flow before trial or license activation.
- Existing activated users continue directly into the app.

## [3.0.3] - 2026-06-30

### Added
- Added share-ready Open Graph images for visualization pages across visualizations, palettes, and dark theme variants.
- Added visualization navigation links throughout the site.

### Changed
- Improved the visualization parameter panel, boolean controls, TimeMD embed styling, Sankey styling, and themed color handling.

## [3.0.0] - 2026-06-28

### Added
- Added configurable base filenames for manual exports and the Live Auto-Export file.
- Added a Live Auto-Export toggle so `screen-time-auto.<ext>` can be disabled while keeping the local JSON snapshot.

### Changed
- Let Live Auto-Export honor the full selected section set, including Extensive exports with raw input sections when users choose them.
- Aligned launch positioning around a one-time paid macOS desktop license with a free trial, no subscription, and no app account.
- Clarified that trial/license validation is separate from local-only screen time, browser history, input tracking, and export data.
- Moved direct downloads and Sparkle update metadata to the canonical timemd.app distribution path.

## [2.5.0] - 2026-05-15

### Added
- Firefox web history support, including standard local Firefox profile databases.
- Automatic local screen-time snapshot at `~/Library/Application Support/time.md/screen-time-snapshot.json`, refreshed without running an export.
- Live formatted auto-export (`screen-time-auto.<ext>`) that follows the user's last selected export format, sections, and relative date range.
- Global MCP server on/off switch in Settings, backed by a runtime guard in `timemd-mcp`.

### Changed
- Web History now reads browser history databases directly again for direct-distribution builds, removing per-browser Apple Events prompts when Safari, Chrome, Firefox, Arc, Brave, or Edge becomes active.

## [2.3.0] - 2026-05-05

### Added
- **Input tracking (opt-in)** — capture keystrokes and cursor activity locally to power per-app typing intensity, top-typed-words, top-typed-keys, and a per-screen cursor heatmap. Off by default; gated behind Accessibility + Input Monitoring permissions. Granular tracking levels for both streams and a global ⌥⌘P pause hotkey.
- Privacy guards: Secure Input mode auto-redacts characters; configurable per-app exclusion list (1Password, Bitwarden, Keychain Access, etc. by default); raw events pruned on a configurable retention window (default 14 days keystrokes / 7 days mouse).
- Input data is exposed to the timemd-mcp server via new tools: `get_cursor_heatmap`, `get_top_typed_words`, `get_top_typed_keys`, `get_typing_intensity`, `get_input_event_counts`.
- Export coordinator can include raw keystroke / mouse rows and the derived aggregates.

### Changed
- Input-tracking tables now live in a sibling `input-tracking.db` rather than the main `screentime.db`. Dashboard and menu-bar queries that take a snapshot copy of the main DB no longer carry the high-volume `mouse_events` rows, restoring snappy load times. A one-time migration moves any existing rows out of `screentime.db` and reclaims the freed pages.

## [2.2.0] - 2026-05-05

### Changed
- **Direct distribution only.** The app is no longer published to the Mac App Store. Releases are notarized and distributed through [timemd.app](https://timemd.app), with auto-updates delivered through Sparkle.
- StoreKit subscriptions were removed in favor of the current direct-license model: a free trial followed by a one-time paid macOS desktop license.

### Removed
- StoreKit / in-app purchase code (`PaywallView`, `SubscriptionStore`, `StoreKitConfiguration.storekit`)
- App Store distribution scaffolding (`fastlane/`, `metadata/`, `ExportOptions-AppStore.plist`)
- iOS app and related documentation — time.md is macOS-only

### Why
The Mac App Store sandbox prevents reading other apps' history files, so web-history tracking can't ship through the store. Going direct lets us keep local browser-history features while using Stripe Checkout for trial setup and one-time desktop licenses.

## [2.0.1] - 2026-04-12

### Added
- Automated timemd.app publishing via `.github/workflows/isolated-publish.yml`

### Changed
- Build bumped to 11

## [2.0.0] - 2026-04-11

### Added
- **Overview** — Color-coded timeline bar of app usage blocks, summary stat cards (total time, daily avg, peak hour, apps used), and top apps breakdown
- **Review** — Switchable bar/pie/trend charts, app vs category grouping, activity heatmap, and full data tables
- **Details** — Vertical session timeline with timestamps, icons, duration bars; sidebar with session stats, top transitions, and context-switch analysis
- **Projects** — Hierarchical project/category view with expandable groups, distribution pie chart, search, and inline category editing
- **Rules** — Bulk category assignment with search, unmapped-only filter, coverage tracking, and category suggestions
- **Reports** — Time distribution charts, weekday averages, grouping by app/category/day, and CSV/JSON/Markdown export

### Changed
- Complete UI rebuild inspired by the Timing app
- Reorganized sidebar: Tracking / Organize / Data / System
- Keyboard shortcuts updated to ⌘1–⌘8

## [1.1.1] - 2026-02-26

### Added
- Refresh data button in sidebar for local database sync

## [1.1.0] - 2026-02-25

### Added
- iOS companion app with cross-device sync
- iPhone Screen Time tracking via DeviceActivity framework
- iCloud sync for viewing combined usage across all Apple devices
- Home Screen widgets (small, medium, lock screen)
- Siri Shortcuts integration ("How much screen time do I have?")
- Device breakdown cards showing usage per device
- Sync status indicators
- Screen Time onboarding flow for iOS
- Export to CSV, JSON, and PDF formats
- Focus streak tracking

### Changed
- Improved overview dashboard with cleaner design
- Enhanced trend charts with Swift Charts
- Better category mapping for apps

### Fixed
- Various UI polish and accessibility improvements

## [1.0.0] - 2026-02-24

### Added
- Initial release
- macOS Screen Time analytics
- Overview dashboard with daily stats
- Trends view with daily/weekly/monthly charts
- Calendar view with day, week, and month modes
- Apps & Categories breakdown
- Session analysis with duration buckets
- Heatmap visualizations
- Custom date range filtering
- App category customization
- Full Disk Access integration for knowledgeC.db
- Privacy-first local-only data processing
- Beautiful glass-morphism design system

---

## Version History

| Version | Date | Highlights |
|---------|------|------------|
| 3.0.6 | 2026-07-02 | Website favicons in Blocking rows |
| 3.0.5 | 2026-07-02 | Path-specific website blocks, nested blocking UI, and lower-overhead background work |
| 3.0.4 | 2026-06-30 | Onboarding now appears before trial or license activation on fresh unauthenticated launches |
| 3.0.3 | 2026-06-30 | Visualization Open Graph images, site navigation, and visualization control refinements |
| 3.0.0 | 2026-06-28 | timemd.app distribution, direct-license positioning, export controls |
| 2.5.0 | 2026-05-15 | Firefox web history, live auto-export snapshots, MCP server toggle |
| 2.2.0 | 2026-05-05 | Direct distribution; StoreKit subscriptions removed; macOS-only |
| 2.0.1 | 2026-04-12 | Automated timemd.app publishing |
| 2.0.0 | 2026-04-11 | Timing-inspired UI rebuild — new Overview, Review, Details, Projects, Rules, Reports |
| 1.1.1 | 2026-02-26 | Refresh data button for local sync |
| 1.1.0 | 2026-02-25 | iOS companion app, iCloud sync, widgets, export features |
| 1.0.0 | 2026-02-24 | Initial release with macOS analytics |

[Unreleased]: https://github.com/codybontecou/time.md/compare/v3.0.6...HEAD
[3.0.6]: https://github.com/codybontecou/time.md/releases/tag/v3.0.6
[3.0.5]: https://github.com/codybontecou/time.md/releases/tag/v3.0.5
[3.0.4]: https://github.com/codybontecou/time.md/releases/tag/v3.0.4
[3.0.3]: https://github.com/codybontecou/time.md/releases/tag/v3.0.3
[3.0.0]: https://github.com/codybontecou/time.md/releases/tag/v3.0.0
[2.5.0]: https://github.com/codybontecou/time.md/releases/tag/v2.5.0
[2.2.0]: https://github.com/codybontecou/time.md/releases/tag/v2.2.0
[2.0.1]: https://github.com/codybontecou/time.md/releases/tag/v2.0.1
[2.0.0]: https://github.com/codybontecou/time.md/releases/tag/v2.0.0
[1.1.1]: https://github.com/codybontecou/time.md/releases/tag/v1.1.1
[1.1.0]: https://github.com/codybontecou/time.md/releases/tag/v1.1
[1.0.0]: https://github.com/codybontecou/time.md/releases/tag/v1.0.0
