# time.md — Native macOS Swift UI Feature Inventory

Scope: `time.md/App/`, `time.md/Features/**`, `time.md/Components/**` only (read-only exploration).
"Reachable" = wired into live navigation from `RootSplitView` sidebar / menus / settings. Several Feature folders contain **legacy views that are compiled but not routed anywhere** — these are marked ⚠️ UNREACHABLE.

---

## 1. App Shell, Navigation & Global Chrome (`App/`)

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 1.1 | Sidebar navigation (NavigationSplitView) | Pick one of 12 destinations grouped into sections: Tracking (Overview, Review, Details), Organize (Projects, Rules, Blocking), Data (Web History, Input, Herdr, Reports, Export), System (Settings) | `App/RootSplitView.swift`, `App/NavigationDestination.swift` | Live |
| 1.2 | Conditional destination visibility | Review is hidden entirely; Input appears only when input tracking is enabled; Herdr appears only when the feature flag AND telemetry setting are both on | `App/RootSplitView.swift` (`visibleDestinations`) | Live |
| 1.3 | Toggle sidebar toolbar button | Collapse/expand the navigation sidebar (tooltip shows ⌘B) | `App/RootSplitView.swift` | Live |
| 1.4 | Granularity picker (toolbar) | Switch time granularity Day / Week / Month / Year; changing it auto-adjusts the date range | `App/RootSplitView.swift` (`GranularityPickerToolbar`) | Live |
| 1.5 | Date navigator (toolbar) | Step to previous period, jump-to-latest-period by clicking the period label, step forward (forward disabled at latest period) | `App/RootSplitView.swift` | Live |
| 1.6 | Usage source filter (toolbar menu) | Toggle which usage sources feed analytics: Mac / Web / iOS ("Select All Sources"); hidden on Blocking/Web History/Input/Herdr/Export/Settings screens | `App/RootSplitView.swift` (`UsageSourcePickerToolbar`) | Live |
| 1.7 | Keyboard shortcuts & app menus | ⌘B toggle sidebar; ⌘1–⌘7 jump to Overview/Details/Projects/Rules/Web History/Reports/Settings; Visibility submenu (Dock+Menu Bar / Menu Bar Only / Dock Only / Hidden); "Check for Updates…" under About (Sparkle) | `App/time.mdCommands.swift`, `App/SparkleUpdater.swift` | Live |
| 1.8 | Time Range command menu | ⇧⌘T Today, ⇧⌘W Last 7 Days, ⇧⌘M Last 30 Days, ⇧⌘Y Last 365 Days, ⌘[ previous period, ⌘] next period, ⇧⌘J jump to today | `App/time.mdCommands.swift` | Live |
| 1.9 | Menu bar extra (popover window) | Glance at today's total screen time, active blocks (with remaining time countdown), top 5 apps for today, plus "Open time.md" and "Quit" buttons; refreshes every 60s | `App/MenuBarExtra.swift` | Live |
| 1.10 | Menu bar label styles | Choose what the menu bar item shows: Clock + Time, Clock Only, or Time Only (today's accumulated time) | `App/MenuBarExtra.swift` (`MenuBarStyle`), Settings pane | Live |
| 1.11 | Locked/unlocked menu bar variants | Before activation the menu bar shows a lock icon and a popover prompting trial/license activation with Open Activation / Quit | `App/LicenseActivationView.swift` (`LicenseMenuBarExtraView`, `LicenseMenuBarLabel`) | Live |
| 1.12 | App visibility modes | Run time.md as Dock + Menu Bar (default), Menu Bar Only, Dock Only, or fully Hidden (reopen via Spotlight/Finder); reopen events route back to the main window | `App/AppVisibilityMode.swift`, `App/time.mdApp.swift` (`TimeMdAppDelegate`) | Live |
| 1.13 | Discord community invite toast | Dismissible bottom-right toast offering to join the time.md Discord (Join button opens URL; dismissal persisted) | `App/RootSplitView.swift` (`DiscordInviteToast`) | Live |
| 1.14 | Demo mode banner | In demo mode a top banner states "Sample data only…" with Start Trial and Exit Demo buttons | `App/RootSplitView.swift` (`demoModeBanner`) | Live |
| 1.15 | Deep-link handling | Opening time.md URLs activates the app and routes license/trial deep links into the activation store | `App/time.mdApp.swift`, `App/LicenseActivationStore.swift` | Live |
| 1.16 | Auto data refresh cadence | Background refresh interval selectable: 30s / 1m / 5m / 15m / 30m (applies to screen-time snapshots + web-history sync; app-switch sessions still recorded instantly) | `App/DataSourceRefreshInterval.swift`, `App/time.mdApp.swift` | Live |

## 2. Onboarding, Licensing & Demo (`App/`)

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 2.1 | 14-slide first-launch onboarding | Paged tour (dots nav, Back/Continue): Welcome → Overview → Details → Projects → Rules → Blocking → Web History → Herdr (flag-gated, omitted in release builds) → Reports → Export → Settings → Privacy → Optional blocking-helper setup → Trial/paywall slide; each slide shows an asset-catalog screenshot | `App/MacOnboardingView.swift` | Live |
| 2.2 | One-time blocking helper install from onboarding | "Set up website blocking helper" button installs the privileged helper (single password prompt) so future domain blocks apply without prompts; skippable ("set up later from Blocking → Domain blocking helper") | `App/MacOnboardingView.swift` (`domainHelperSetupControls`) | Live |
| 2.3 | Trial / paywall slide | Start 14-day trial via Stripe Checkout (card required, returns to app automatically), paste a `TMDTRIAL-…` trial token or `TMD-XXXX…` paid key, Buy License link to portal, Paste Key from clipboard, live status pills (checking/trialing/activated/error) | `App/MacOnboardingView.swift` (`MacOnboardingPaywallView`) | Live |
| 2.4 | Post-onboarding license gate | Full-window gate after onboarding if not unlocked: Start Free Trial (Stripe), paste/activate key, buy-license link, privacy notes, status pills | `App/LicenseActivationView.swift` (`LicenseActivationGateView`) | Live |
| 5.x | Demo mode entry | From onboarding paywall: "Explore Demo Data" launches the whole app against realistic sample data with no permissions or license required | `App/MacOnboardingView.swift`, `App/DemoMode.swift`, `App/AppEnvironment.swift` | Live |
| 2.5 | License settings management | See entitlement title/detail/status, Verify Now re-validates entitlement, Reset (with confirmation dialog) wipes activation so the app locks again | `App/LicenseActivationView.swift` (`LicenseSettingsSection`) | Live (Settings ▸ License & Trial) |
| 2.6 | Keychain-backed activation storage | Trial tokens/licenses persisted in Keychain; deep links activate trials automatically | `App/LicenseActivationKeychain.swift`, `App/LicenseActivationStore.swift`, `App/LicenseActivationService.swift`, `App/LicenseActivationModels.swift` | Support (no direct UI beyond above) |

## 3. Overview (Tracking) — `Features/Overview/TimingOverviewView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 3.1 | Summary stat cards | See Total Time, Daily Average, Peak Hour (with its duration), Top App (name + duration) for the filtered period at a glance | `Features/Overview/TimingOverviewView.swift` | Live |
| 3.2 | Period-over-period delta badge | See % change vs previous period (green down / red up arrow badge next to page title) | same | Live |
| 3.3 | Trend chart card | Hover line/area chart of hours per day (or per hour when Day granularity) with hover annotation; click opens Details | same | Live |
| 3.4 | Distribution donut card | Hover slices for app share (top 6 apps + Other bucket with legend); click opens Projects | same | Live |
| 3.5 | Top Apps bar chart card | Hover bars for share/duration of top 5 apps; click opens Projects | same | Live |
| 3.6 | Activity heatmap card | Hover weekday×hour cells for exact tracked time; click opens Details | same | Live |
| 3.7 | Web History overview strip | See visit count, top domain, ranked top-5 domain list with share bars, and hourly visits bar chart for the period; deferred loading placeholder/skeletons; click opens Web History | same | Live |
| 3.8 | Insight ticker | Auto-scrolling horizontal ticker of generated insights (icon colored by positive/negative/neutral sentiment); manual drag mode when auto-scroll disabled | same, `Components/TickerScrollView.swift` | Live |
| 3.9 | Detailed Breakdown disclosure | Expandable ranked table of all apps: rank, icon, name, time, session count, % share with mini progress bars; subtitle shows longest session | same | Live |
| 3.10 | Loading skeleton & error states | Skeleton loaders while dashboard/web history load; error view on failure | same | Live |

## 4. Review — `Features/Review/TimingReviewView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 4.1 | Group-by toggle | Switch all charts between Apps and Categories grouping | `Features/Review/TimingReviewView.swift` | Live (hidden from sidebar via `visibleDestinations`, but still routable code path) |
| 4.2 | Four-up visualization dashboard | Simultaneously see Time Trend (line/area), Distribution donut (+Other), Top-N bar chart, and weekday×hour Activity Heatmap | same | Same |
| 4.3 | Detailed breakdown disclosure | Expandable ranked app or category table (rank/icon/name/time/sessions/% or rank/category/time/%) | same | Same |

> Note: `NavigationDestination.review` exists but RootSplitView filters `.review` out of visible destinations, so this screen is currently unreachable through the UI.

## 5. Details — `Features/Details/TimingDetailsView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 5.1 | Session timeline | Scroll vertical timeline of individual app sessions with start/end times, icons, durations, and relative duration bars | `Features/Details/TimingDetailsView.swift` | Live |
| 5.2 | Per-app filter chips | Click "All Apps" or any of the top-15 app chips (icons shown) to filter the timeline to that app; resets pagination | same | Live |
| 5.3 | Paginated loading ("Load more") | Load additional sessions in pages of 200 when more remain | same | Live |
| 5.4 | Sidebar summary stats | Total sessions, total time, average session length, unique apps | same | Live |
| 5.5 | Top transitions panel | See most frequent app→app switches with icons and counts (async-loaded analytics) | same | Live |
| 5.6 | Context switching panel | Total context switches plus peak hour and peak switch count | same | Live |

## 6. Projects — `Features/Projects/TimingProjectsView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 6.1 | Category/project hierarchy list | Browse categories as collapsible groups with app counts, total time, share progress bar and percentage; expand/collapse each or Expand/Collapse All | `Features/Projects/TimingProjectsView.swift` | Live |
| 6.2 | Per-app category assignment | Pencil button opens popover to assign an app to a category (free-text field + quick-pick chips of existing categories), Save or Remove mapping | same | Live |
| 6.3 | Search | Filter projects/apps/categories by text | same | Live |
| 6.4 | Distribution pie sidebar | Pie chart (top 8 categories) with legend of category times | same | Live |
| 6.5 | Stats sidebar | Categories count, total apps, total time, top project | same | Live |

## 7. Rules — `Features/Rules/TimingRulesView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 7.1 | Categorization rules table | See every app with its current category, tracked time, and edit/delete controls | `Features/Rules/TimingRulesView.swift` | Live |
| 7.2 | Inline category editing | Pencil starts inline edit (text field + confirm/cancel); trash deletes an existing mapping | same | Live |
| 7.3 | Bulk assignment | Multi-select rows via checkboxes (incl. select-all header), type one category name, Assign to all selected; Clear selection | same | Live |
| 7.4 | Search & unmapped filter | Search apps; "Unmapped only (n)" toggle surfaces uncategorized apps | same | Live |
| 7.5 | Coverage tracker | Sidebar shows mapped/total counts, coverage bar colored by threshold (>80% green, >50% warn), % label | same | Live |
| 7.6 | Suggestions chips | One-click fill of common categories (Development, Communication, Design, Browsing, Entertainment, Productivity, Social Media, Writing) | same | Live |

## 8. Blocking — `Features/Blocking/`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 8.1 | Add a block | Create an on/off block for a Website (domain or domain/path) or an App (bundle ID or name), optional display name; takes effect immediately | `Features/Blocking/BlockingView.swift`, `BlockingViewModel.swift` | Live |
| 8.2 | Block list with on/off toggles | Each rule row shows favicon/app icon, BLOCKED/VIEWABLE status pill, plain-language description; switch toggles enforcement instantly; context menu offers Turn on/off + Delete | same | Live |
| 8.3 | Website block grouping | Domain blocks are grouped by registrable host; subdomain and path-specific blocks nest under parents with disclosure chevrons, nested-count badges, MIXED/BLOCKED/VIEWABLE group status; collapse/expand via chevron or context menu | same | Live |
| 8.4 | Path-specific website blocks | Blocking `example.com/path` redirects only matching tabs (browser-automation permission prompt explained via alert); rest of site stays accessible | same | Live |
| 8.5 | Delete blocks | Trash button deletes a rule (context-menu Delete too) | same | Live |
| 8.6 | Helper status & setup | Card shows privileged helper state (healthy/not installed/needs upgrade/unhealthy/not needed) with explanatory copy; Set up / Upgrade helper button installs/upgrades once | same | Live |
| 8.7 | Safety bulk actions | "Run diagnostics" verifies helper/recovery state (healthy/degraded/broken summary); "Turn off all blocks" disables every block and reconciles enforcer state | same | Live |
| 8.8 | Refresh | Manual Refresh button reloads rules, reconciles domains, reruns diagnostics | same | Live |
| 8.9 | Launch-time enforcement sync | (Non-UI support) blocking rules synchronized and domain blocks reconciled on launch so blocks survive restarts | `App/time.mdApp.swift` | Support |

## 9. Web History — `Features/WebHistory/WebHistoryView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 9.1 | Browser picker | Filter all history by browser source (All + installed/enabled browsers: Safari, Chrome, Firefox, Arc, Brave, Edge) | `Features/WebHistory/WebHistoryView.swift` | Live |
| 9.2 | Metrics strip | Total Visits, unique Domains, Daily Avg, Peak Hour pills | same | Live |
| 9.3 | Timeline tab | Chronological visit table (date headers, time, title/URL, domain, source browser icon); search field filters URLs/titles/domains (submit or clear); clicking a row opens the URL; capped at latest 500 visits notice | same | Live |
| 9.4 | Top Domains tab | Horizontal bar chart of top 10 domains + full ranked table (#, domain, visits, %, last seen) with share bars; expand a domain to lazily load its top pages (title/path/visit count) and clickable visit-time chips; domain names open the site | same | Live |
| 9.5 | Activity tab | Daily visits bar chart and hourly distribution chart (work-hours bars emphasized) | same | Live |
| 9.6 | Permission error recovery | Full Disk Access permission errors render a clickable "System Settings → Privacy & Security" deep link | same | Live |
| 9.7 | Extension-only indicator | Header badge shows EXTENSION ONLY collection mode when enabled | same | Live |
| 9.8 | Local archive persistence | (Settings side) Opt in to persist visits in time.md's local web-history.db so history survives browser-side clears; delete archive with confirmation | `App/RootSplitView.swift` (webHistoryArchivePanel/browserSettingsSection), `App/BrowserSettingsStore.swift` | Live |

## 10. Input Tracking — `Features/Input/`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 10.1 | Input dashboard w/ tabs | Three tabs: Cursor Heatmap, Top Typed, Intensity; disabled hero explains opt-in nature when master toggle is off; per-stream off messages point to Settings | `Features/Input/InputTrackingView.swift` | Live (visible only when input tracking enabled) |
| 10.2 | Cursor heatmap | Canvas heatmap of cursor position density (32px bins, brighter = more samples) with red click-location dots; filter by app picker and by Screen (multi-monitor letterboxed to real display aspect) | same | Live |
| 10.3 | Top typed words/keys | Words vs Keys segmented mode; top-50 lists with counts; Redact toggle masks words with bullets; level-gated notes explain required capture levels | same | Live |
| 10.4 | Typing intensity timeline | Keystrokes-per-minute (≤1 day ranges) or per-hour bar chart | same | Live |
| 10.5 | Input tracking settings | Master kill-switch toggle; Input Monitoring permission status with Open System Settings button; independent Keystrokes level picker (activity-only → per-key counts → full content, full content requires explicit confirmation alert) and Cursor level picker; raw-event retention slider 1–30 days; Pause Now / Resume Now capture pause (global hotkey ⌥⌘P = pause 30 min, with paused-until countdown); Delete all input data with destructive confirmation | `Features/Input/InputTrackingSettingsSection.swift` | Live (Settings ▸ Input Tracking) |

## 11. Herdr — `Features/Herdr/HerdrTelemetryView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 11.1 | Herdr telemetry dashboard | Stat cards (Focus Time, Apps/Repos, Intervals, Cache); App/Repo work-time ranking with share bars; Daily Focus bar chart | `Features/Herdr/HerdrTelemetryView.swift` | Live (debug flag + setting gated) |
| 11.2 | Enable/disable & auto-sync | Toggle enables import; ensures Herdr bridge config, emits snapshot, imports new focus intervals; view auto-refreshes every 30s while enabled | same | Live |
| 11.3 | Connection status card | State, event-file readiness/size, imported interval count, last-sync time, status messages | same | Live |
| 11.4 | Recent agent traces | (Code present) agent trace summaries: agent/provider/model, message/tool-call/token counts, repo root | same (recentTracesCard currently not rendered in body) | Partial |
| 11.5 | Herdr telemetry settings pane | Toggle work tracking; status block (state, herdr CLI found at path, event file readiness, totals, last sync, recent repo focus lines); Open Herdr dashboard shortcut; auto-importer lifecycle managed | `App/RootSplitView.swift` (`herdrTelemetrySection`), `App/HerdrIntegrationService.swift` | Live (flag-gated pane) |

## 12. Reports — `Features/Reports/TimingReportsView.swift`

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 12.1 | Grouped report charts | Segment By App / By Category / By Day drives distribution bar charts (top 10) | `Features/Reports/TimingReportsView.swift` | Live |
| 12.2 | Weekday averages chart | Bar chart of avg hours per weekday with duration annotations | same | Live |
| 12.3 | Report tables | Ranked data table matching the selected grouping (app/category/day) | same | Live |
| 12.4 | Quick export | Format picker (all ExportFormat cases) + Export button writes file via export coordinator and reveals it in Finder; failure alert | same | Live |
| 12.5 | Summary cards | Total Time, Apps Tracked (+categories count), Top App cards | same | Live |

## 13. Export — `Features/Exports/ExportsView.swift` (+ preset editor)

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 13.1 | Two-column export workspace | Left rail with searchable panes (Configure / Filters / Destination / Automation / Run Export), current-export summary card, Preview and primary Export buttons pinned at bottom | `Features/Exports/ExportsView.swift` | Live |
| 13.2 | Export modes | General (summary/top apps/categories/trends), Extensive (every section incl. raw sessions, web history, analytics, input tracking), Custom (manual selection) | same | Live |
| 13.3 | Multi-format export | Select one or many formats simultaneously (CSV, JSON, YAML, Markdown, Obsidian per format cards); exports N files at once ("Export N Formats") | same | Live |
| 13.4 | Section selection | Grid of toggles across Screen Time / Web Browsing / Analytics sections with per-section descriptions and live count | same | Live |
| 13.5 | Custom date range | Header date-range button opens popover with start/end date pickers + quick presets (Today, This Week, This Month, Last 7 Days, Last 30 Days, This Year) and Reset | same (`ExportDateRangePicker`) | Live |
| 13.6 | Source filters | Any combination of Mac / Web / iOS sources (at least one must stay selected; Select All) | same | Live |
| 13.7 | Filter presets | Chip row: All Data, built-in presets (work-hours/weekend/time-of-day/duration flavored), and user presets; New Preset opens full editor sheet | same, `Features/Exports/ExportFilterPresetEditor.swift` | Live |
| 13.8 | Preset editor | Name the preset; pick sources; pick apps (searchable multi-select sheet); add multiple time-of-day ranges (Time Range Editor sheet); weekday selection with All / Weekdays Only / Weekends Only quick selects; min/max session-duration pickers with presets; save/cancel footer | `Features/Exports/ExportFilterPresetEditor.swift` | Live |
| 13.9 | User preset management | Edit / Duplicate / Delete user presets via chip overflow menu | `Features/Exports/ExportsView.swift` | Live |
| 13.10 | Direct app/category filtering | Filter rows open Select Apps / Select Categories sheets with select-all/clear-all and live selection counts | same | Live |
| 13.11 | Local-folder delivery | Destination segmented control: local folder vs external API; folder chooser (file importer), reset to default `~/Downloads/time.md Exports` | same | Live |
| 13.12 | External API delivery | Configure endpoint URL, HTTP method, body mode, auth mode (incl. API-key header name), retries (0–5), timeout stepper (5–120s); custom non-secret headers editor (enable/name/value/delete); secret stored in Keychain (Save Secret / Clear); Save API Destination; Test Connection showing HTTP status; warning banner when sensitive sections go off-device | same | Live |
| 13.13 | Filename templates | Separate templates for manual exports and live auto-export with live preview of normalized filename + timestamp/format suffixes | same | Live |
| 13.14 | Scheduled exports | Daily schedule: time-of-day picker, relative date range (Yesterday/Today/Last 7/Last 30/This Week/Last Week/This Month/Last Month), enable toggle, Save/Update Schedule, Run Now, Remove, last-run success/error summary | same | Live |
| 13.15 | Live Auto-Export | Keep a formatted file continuously refreshed locally in the chosen destination with current format/sections/range; large-file warning for raw-input sections; changing config persists auto-save settings and triggers rewrite; stale files removed when template changes | same | Live |
| 13.16 | Export preview sheet | Generates expected output per format: file cards with size, warnings list, truncated middle for huge files, Copy-to-clipboard per file, Refresh, Try Again on failure | same | Live |
| 13.17 | Progress & results | Progress bar with status text during export; success summary (delivered count, filenames, endpoint) with Show-in-Finder; dismissible error panel | same | Live |
| 13.18 | Snapshot JSON auto-save | (Background behavior surfaced in UI copy) a snapshot JSON is maintained automatically regardless of schedule | same | Support |

## 14. Settings (`App/RootSplitView.swift` — `SettingsScaffoldView`)

Settings has its own left rail with search, four groups, and a "Reset to Defaults" button.

### Interface group
| # | Feature | What the user can do | Status |
|---|---------|----------------------|--------|
| 14.1 | Appearance overview | Single pane aggregating theme tiles, app/menu bar options, insight ticker, visibility, system status rows, restart notice | Live |
| 14.2 | Color themes | Pick among ThemePreset presets (time.md, Midnight, Graphite Violet, Editor Dark, Daybreak, Warm Console, Monochrome, System) with color-swatch previews; dark/light/system appearance applied app-wide incl. menu bar | Live |
| 14.3 | App name display | Short Name vs Bundle Identifier everywhere app names appear | Live |
| 14.4 | Insight ticker controls | Auto-scroll toggle + Pause-on-Hover toggle (dependent) | Live |
| 14.5 | Visibility pane | Radio-style choice of the four AppVisibilityModes with footnotes explaining Dock/Cmd-Tab implications | Live |
| 14.6 | Status panel | Quick rows linking to Browsers / Data Refresh / CLI Access / Telemetry / License panes with live badges | Live |
| 14.7 | Restart time.md | "Restart time.md…" button relaunches the app (some changes require restart) | Live |

### Data Collection group
| # | Feature | What the user can do | Status |
|---|---------|----------------------|--------|
| 14.8 | Web Browsers pane | Per-browser tracking toggles for installed Safari/Chrome/Firefox/Arc/Brave/Edge ("N/A" if uninstalled); experimental "Browser extensions only" mode (extension-fed visits via local loopback 127.0.0.1:52781, no direct DB reads); Safari Web Extension status + Open Safari Settings; persist-web-history toggle + delete-archive action | Live (`App/SafariWebExtensionSupport.swift`, `App/BrowserSettingsStore.swift`) |
| 14.9 | Data Refresh pane | Choose background refresh cadence (30s–30m) with explanation of what it affects | Live |
| 14.10 | Web History pane | Archive persistence toggle + Delete Persisted Web History (confirmation alert) + storage-path footnote | Live |
| 14.11 | Blocking pane | Pointer card explaining rules live in the Blocking view; "Open Blocking" jumps there | Live |

### Automation group
| # | Feature | What the user can do | Status |
|---|---------|----------------------|--------|
| 14.12 | CLI Access pane | Install/Repair/Uninstall bundled `timemd` CLI into ~/.local/bin; PATH warning with copyable snippet; example commands block (`timemd today`, `top-apps`, `sql`); Agent Skills: reveal/copy skills directory, copy-paste agent prompt | Live (`App/CLIIntegrationService.swift`) |
| 14.13 | Input Tracking pane | Embeds `InputTrackingSettingsSection` (see 10.5) | Live |
| 14.14 | Device Sync pane | iCloud sync with iPhone/iPad via private CloudKit database (`TimeMdCloudSyncSettingsSection`, defined outside reviewed scope) | Live (section body out of scope) |
| 14.15 | Herd Telemetry pane | See 11.5 (hidden unless feature flag enabled — debug-only flag) | Live (gated) |

### System group
| # | Feature | What the user can do | Status |
|---|---------|----------------------|--------|
| 14.16 | Integrations pane | Status rows linking to Browsers / CLI / Herd integration panes | Live |
| 14.17 | Support pane | Join Discord card; Email Support card opening a pre-filled mailto with app version/build, bundle ID, macOS version, device model/architecture, locale diagnostics | Live |
| 14.18 | License & Trial pane | See 2.5 | Live |
| 14.19 | Settings search & reset | Search box filters panes by title/subtitle; Reset to Defaults restores themes, name display, ticker, visibility, menu-bar style, refresh cadence | Live |

## 15. Components (`Components/`)

| # | Feature | What the user can do | File(s) | Status |
|---|---------|----------------------|---------|--------|
| 15.1 | AppIconView / AppIconLabel | Renders real macOS app icons from bundle IDs (preloaded caches elsewhere) with generic fallback, used in every app list/table/chart | `Components/AppIconView.swift` | Live |
| 15.2 | TickerScrollView | Horizontally scrolling insight ticker: automatic mode (continuous left scroll, optional pause-on-hover) or manual drag mode | `Components/TickerScrollView.swift` | Live |

## 16. ⚠️ Legacy / Unreachable Views (compiled, NOT routed from any navigation)

Verified by cross-referencing all initializers — none of these types are instantiated outside their own folder:

| # | View | Capabilities it would offer | File(s) | Reachability |
|---|------|------------------------------|---------|--------------|
| 16.1 | CalendarView | Month calendar grid of daily totals with month navigation, day selection, and embedded day detail | `Features/Calendar/CalendarView.swift` | ⚠️ Unreachable (only referenced within Calendar folder) |
| 16.2 | CalendarAnalysisView | Google-Calendar-style two-panel layout: month grid + day-detail sidebar (hourly app usage, hourly totals, top apps for selected day) | `Features/Calendar/CalendarAnalysisView.swift` | ⚠️ Unreachable |
| 16.3 | AppleCalendarView | Apple-Calendar-style surface whose mode follows global granularity: day timeline, week timeline, month grid (day click drills into day granularity), year grid (month click drills into month), with expand binding and toolbar | `Features/Calendar/AppleCalendarView.swift` | ⚠️ Unreachable |
| 16.4 | CalendarDayTimelineView | Day view: hour-row timeline of screentime blocks + app-filter sidebar rows (click to isolate/hide apps) using MiniMonthCalendarView for date picking | `Features/Calendar/CalendarDayTimelineView.swift` | ⚠️ Only reachable from AppleCalendarView (itself unreachable) |
| 16.5 | CalendarWeekTimelineView | Week grid of per-day columns with hover tooltips, tap-to-select blocks | `Features/Calendar/CalendarWeekTimelineView.swift` | ⚠️ Same |
| 16.6 | CalendarMonthGridView | Month grid where each day cell lists that day's app entries; onSelectDay callback | `Features/Calendar/CalendarMonthGridView.swift` | ⚠️ Same |
| 16.7 | CalendarYearGridView | Year view: 4×3 mini-month grid highlighting days with data; MiniMonthCalendarView per month | `Features/Calendar/CalendarYearGridView.swift` | ⚠️ Same |
| 16.8 | MiniMonthCalendarView | Compact month navigator used by day/year grids | `Features/Calendar/MiniMonthCalendarView.swift` | ⚠️ Internal to Calendar folder |
| 16.9 | BlockDetailPopover / BlockHoverTooltip / BlockDetailSidebar | Hover tooltip + selection-keyed detail sidebar for calendar blocks | `Features/Calendar/BlockDetailPopover.swift` | ⚠️ Unreachable |
| 16.10 | TrendsView | Trend chart with Total vs stacked By-App modes, brush range selection, click-a-point to inspect that hour's app mix | `Features/Trends/TrendsView.swift` | ⚠️ Unreachable |
| 16.11 | SessionsView | Session-analytics sub-page with four modes: Typical Day, Distribution, Context Switching, Transitions (bucketed hover/select) | `Features/Sessions/SessionsView.swift` | ⚠️ Unreachable |
| 16.12 | AppsCategoriesView | Apps-vs-Categories breakdown with inline per-app category draft editing and hover highlights | `Features/AppsCategories/AppsCategoriesView.swift` | ⚠️ Unreachable |
| 16.13 | DistractingHoursView | Distraction heatmap with All/Work/Evening/Weekend cell presets (clicking presets scopes analysis) | `Features/DistractingHours/DistractingHoursView.swift` | ⚠️ Unreachable |
| 16.14 | AdvancedTimeFiltersView + AdvancedFiltersBadge | Popover for advanced time filters: time-of-day ranges, weekday filter, duration thresholds (presets 30s+…1h+), Clear All; badge indicates active filters | `Features/Filters/AdvancedTimeFiltersView.swift` | ⚠️ Unreachable (GlobalFilterStore supports these filters but no live UI mounts the popover) |
| 16.15 | OverviewView + InsightCards | Earlier Overview implementation with Today Delta card, sparkline/hourly trend/peak hour/apps used/top-app spotlight/longest-session/mini heatmap cards, Calendar preview card (day/week/month previews), FROM→TO transition table, insights panel | `Features/Overview/OverviewView.swift`, `Features/Overview/InsightCards.swift` | ⚠️ Unreachable (superseded by TimingOverviewView) |

---

## Cross-cutting observations

- **Gating model:** Data collectors only start after entitlement unlock (`startAppServicesIfNeeded`); demo mode swaps the environment to sample data and disables live-only settings.
- **Feature flags:** `enableInspector`, `enableAdvancedInteractions` default true; `enableExperimentalCategoryMapping` false; `enableHerdrIntegration` DEBUG-only — so the entire Herdr surface is invisible in release builds (`App/FeatureFlags.swift`).
- **Granularity:** exactly four cases (Day/Week/Month/Year) shared by toolbar, menus, and legacy AppleCalendarView mode mapping.
- **Review destination** is defined and implemented but explicitly filtered out of the sidebar (`$0 != .review`), leaving `TimingReviewView` dead in the current build.
