# time.md — Feature Baseline

> **Purpose:** Canonical inventory of every feature time.md supports, derived from a full read-only audit of the codebase (v3.0.7). This file is the baseline for structuring the featureset and managing documentation. Deep per-component inventories live in [`docs/features/`](features/).
>
> **Method:** Six parallel source audits (macOS UI, macOS services, CLI/skills, mobile, backend/commerce, extension/site) plus direct verification of build targets, entitlements, localization, and CI. Every feature below cites evidence in the component inventories.

**Feature status taxonomy**

| Status | Meaning |
|---|---|
| ✅ Live | Reachable and enabled for users today |
| 🚩 Gated | Implemented but hidden behind a flag, permission, or platform condition |
| 🗄️ Legacy | Compiled/present but unreachable or superseded — not part of the current UX |
| 🔮 Deferred | Designed + code present, intentionally not shipped in the MVP |

---

## 1. Product surfaces at a glance

| Surface | What it is | Inventory |
|---|---|---|
| macOS app (`time.md/`) | SwiftUI screen-time analytics app: tracking, analytics views, blocking, exports, sync | [macos-ui](features/macos-ui-inventory.md), [macos-services](features/macos-services-inventory.md) |
| `timemd` CLI + agent skills | JSON-only query CLI with SQL passthrough; bundled SKILL.md files for coding agents | [cli-skills](features/cli-skills-inventory.md) |
| Mobile companion (`mobile/`) | Expo/RN iOS app: Screen Time bridge, iCloud sync, digest notifications, export | [mobile](features/mobile-inventory.md) |
| Browser extension | Chromium/Firefox/Safari MV3 bridge streaming visits to the Mac over loopback HTTP | [extension-site](features/extension-site-inventory.md) |
| Commerce backend (`functions/api`, D1) | Stripe checkout/trials/licensing/downloads/funnel analytics on Cloudflare Pages | [backend-commerce](features/backend-commerce-inventory.md) |
| Sync relay (`sync-worker/`) | Zero-knowledge encrypted Mac↔Android ciphertext relay (deferred MVP) | [backend-commerce](features/backend-commerce-inventory.md) |
| Website (`site/`) | timemd.app marketing portal, docs hub, visualizations gallery, Sparkle appcast | [extension-site](features/extension-site-inventory.md) |

---

## 2. Data collection & tracking (macOS)

- ✅ **Direct foreground-app tracking** — NSWorkspace activation observer writes finalized sessions (≥2 s) into local SQLite `screentime.db`; sleep/wake aware.
- 🚩 **knowledgeC-derived history** — legacy rows retained and deduped against direct observations (overlap-aware); **no active knowledgeC ingestion code remains** (docs drift — see §12).
- ✅ **Browser history collection** — reads native history DBs of Safari, Chrome, Firefox, Arc, Brave, Edge via temp-copy snapshots (60 s cache reuse).
- ✅ **Local web-history archive** — opt-in persistence to `web-history.db` so analytics survive browser-side history clears.
- 🚩 **Extension-only collection mode** — experimental mode where visits arrive exclusively from the browser extension over loopback HTTP instead of DB reads.
- ✅ **Live auto-snapshot** — `screen-time-snapshot.json` mirror refreshed on launch / after sessions / day change / periodic cadence (30 s–30 m selectable).
- 🚩 **Input tracking** (opt-in, Accessibility + Input Monitoring): keystroke levels (off/activity/per-key/full-content w/ explicit confirm), cursor levels (off/heatmap/clicks/trail); Secure Input auto-redaction; per-app exclusions; ⌥⌘P pause hotkey (30 min); retention pruning (14 d keys / 7 d mouse default); aggregates: typed words, typed keys, typing intensity, cursor heatmap, per-bundle counts.
- ✅ **Herdr telemetry ingest** (DEBUG-flag gated) — consumes coding-agent focus intervals + traces from Herdr NDJSON event stream into its own store.

## 3. Analytics & views (macOS)

- ✅ **Overview dashboard** — stat cards (total, daily avg, peak hour, top app), period-over-period delta badge, trend chart, distribution donut, top apps bars, weekday×hour heatmap, web-history strip, insight ticker, detailed breakdown table, skeletons/error states.
- ✅ **Details view** — vertical session timeline, per-app filter chips, pagination, session stats sidebar, top transitions + context-switching panels.
- ✅ **Projects** — category hierarchy with expand/collapse, per-app category assignment popover, search, distribution pie, stats sidebar.
- ✅ **Rules** — categorization rules table, inline edit/delete, bulk assignment, search + unmapped filter, coverage tracker, suggestion chips.
- ✅ **Reports** — group-by app/category/day charts, weekday averages, data tables, quick export, summary cards.
- ✅ **Web History view** — browser picker, metrics strip, timeline (searchable, capped 500), top domains with drill-down pages, daily/hourly activity charts, FDA error recovery link, extension-only badge.
- ✅ **Input Tracking dashboard** — cursor heatmap (per-screen/per-app filters, click dots), top typed words/keys with redaction toggle, intensity timeline; visible only when tracking is enabled.
- ✅ **Herdr telemetry dashboard** (flag-gated) — focus stats, repo/app rankings, daily focus chart, connection status, settings pane.
- ✅ **Blocking view** — create website/app/category blocks, instant toggles, nested domain/path grouping, path-specific blocks, helper status card, diagnostics, bulk disable, refresh.
- ✅ **Removed legacy surface (2026-08)** — the previously unreachable views (full Calendar suite, TrendsView, SessionsView, AppsCategoriesView, DistractingHoursView, AdvancedTimeFiltersView, legacy OverviewView+InsightCards, and the Review screen + its `review` navigation destination) were deleted from the codebase; the `time.md` and `timemd` schemes build clean without them.

## 4. Blocking & interventions (macOS)

- ✅ **Exponential block policy engine** — cooldown = base × multiplier^strikes, decay behaviors, rule precedence, strike history independent of rule edits; dedicated rules DB.
- ✅ **Domain blocking via privileged helper** — one-time admin-approved LaunchDaemon; staged state; `/etc/hosts` entries + optional pf anchor; subdomain expansion; diagnostics (healthy/degraded/broken) and conservative recovery/uninstall.
- ✅ **App blocking** — hide/terminate/activate-blocker actions by bundle/name/category; protected-app guard; always-on-top block notice window; activation watcher.
- ✅ **Path-specific website blocks** — AppleEvents-driven tab check/redirect inside browsers (e.g., block one subreddit, keep the rest of the site).
- ✅ **Browser-extension loopback server** — `127.0.0.1:52781/v1/url-access`; origin allowlist; ingestion-only; returns allow/block verdicts with remaining time; drives instant per-tab redirect interstitials.

## 5. Export & automation (macOS)

- ✅ **Formats** — CSV, JSON, YAML, Markdown, Obsidian Markdown (YAML payload fully in frontmatter); multi-format export in one run.
- ✅ **Sections** — summary/apps/categories/trends/sessions/heatmap/raw sessions/web history/top domains/context switches/app transitions/period comparison + input-tracking sections incl. raw keystroke/mouse events.
- ✅ **Modes & presets** — General/Extensive/Custom; user filter presets (sources, apps, categories, time-of-day ranges, weekdays, duration thresholds) with editor/duplicate/delete.
- ✅ **Delivery** — local folder or external API endpoint (POST/PUT/PATCH, JSON-envelope or raw body, Bearer/API-key auth, custom headers, Keychain-held secrets, test connection, sensitive-data warning).
- ✅ **Scheduled export** — single daily schedule with relative ranges, catch-up after sleep, Run Now, last-run status.
- ✅ **Live Auto-Export** — continuously refreshed formatted file following last-used format/sections/range; filename templates with preview.
- ✅ **ExportKit framework** — reusable Swift package (separate Xcode target) powering renderers/previews/path planning.
- ✅ **Snapshot auto-save** — canonical readable JSON mirror regardless of export config.

## 6. Sync (macOS ↔ iOS ↔ future Android)

- ✅ **iCloud CloudKit sync ("Device Sync")** — private database, custom zone `TimeMdSync`, record type `TimeMdDailyUsageSnapshot`, encrypted payload, deterministic device-day record names, 5-minute scheduler, snapshot builder/importer with clean replacement semantics; off by default.
- 🔮 **Cross-platform E2EE relay (Mac↔Android)** — AES-256-GCM space key in Keychain, QR pairing (`timemd://sync-pair`), zero-knowledge relay client, device management; implemented end-to-end but not surfaced in MVP.

## 7. Licensing, trials & monetization

- ✅ **macOS app** — 14-slide onboarding with paywall slide; post-onboarding license gate; demo mode with sample data; Keychain-backed trial/license storage; `timemd://` deep-link trial return; license settings pane (verify/reset); menu-bar locked variants.
- ✅ **Commerce API (Cloudflare Pages Functions + D1)** — license checkout, card-backed 14-day trial checkout ($19.99 default price), webhook fulfillment (signature-verified), success-page verification returning plaintext activation key, trial heartbeat/state machine (pending→active→expired→converted, device-bound), license activation heartbeats (no seat cap), forced license-email resend (Cloudflare Email Service), gated paid download / ungated trial download / version-pinned download (R2 → URL → GitHub cascade), whitelist-only funnel analytics beacon.
- ✅ **Sales analytics** — `sales_events` funnel table with UTM/referrer/country capture, dedupe keys; site-side instrumentation (session IDs, landing path, checkout/download CTA beacons, cancel-page detection).
- ✅ **Beta promo-code tooling** — Stripe coupon + promotion-code generator script with CSV manifest.

## 8. CLI & agent integration

- ✅ **40-command catalog** — totals, top apps/categories, period comparison, sessions/detail, longest sessions, buckets, focus blocks, context switches, transitions, hourly/daily/weekday/heatmap/typical-day/time-of-day splits, weekend vs weekday, daily app breakdown, first-last use, active days, web/media usage, category trends/mappings, devices, stream types, new/abandoned apps, usage streaks, pickup count, metadata provenance, 5 input-tracking commands, raw SQL passthrough (SELECT/WITH/EXPLAIN only, attached `cat`/`inp` DBs).
- ✅ **Contract** — pretty JSON on stdout, errors stderr/exit 1, kebab-case aliases + `call` canonical mode, `--json '{…}'` args, flexible date specifiers (keywords/relative n d-w-m-y/ISO; unknown falls back to 7d), live-session injection, dedup of direct vs knowledgeC rows, env overrides (`TIMEMD_DATA_DIR`, `SCREENTIME_DB_PATH`+guard).
- ✅ **Install & skills** — Settings ▸ CLI Access install/repair symlink to `~/.local/bin`; five bundled agent skills (default workflow, SQL, reports, input privacy-first, troubleshooting) shipped in app Resources.
- ℹ️ MCP server mentioned in CHANGELOG (global on/off switch, `timemd-mcp` runtime guard) — no separate MCP target in the current project; treat as historical/needs-owner-input.

## 9. Mobile companion (iOS)

- ✅ **Five tabs** — Overview (filters Day–Year × Mac/Web/iOS sources, hero budget card w/ projection + status badges, SVG trend/donut/bars/hourly map, ~370-day rolling archive), Activity (app/site lists w/ include-exclude toggles, browser-history import: CSV/JSON/Takeout/HTML/text), Data (iCloud sync hub: auto-exchange every 5 min + manual push/pull/check), Export (mode/range/source presets; JSON/CSV/YAML/Markdown/Obsidian; share sheet), Settings (daily budget, digest time, digest scheduling, connector info).
- ✅ **Native iOS bridge** — FamilyControls authorization; DeviceActivityData aggregate + detailed/hourly usage with cross-device attribution (requires iOS 26.4+ full access); App Store lookup name resolution (identifier only, 30-day cache); CloudKit push/pull/debug round-trip probe.
- ✅ **Notifications** — daily digest via expo-notifications fallback (native dynamic digests pending DeviceActivityMonitor extension), preview notification, Android channel.
- 🚩 **Mock provider** — deterministic demo data when native module absent (Expo Go).
- 🔮 **Deferred Android prototype** — UsageStats reader, AlarmManager digest scheduler/boot receiver, AES-GCM crypto; present but not exposed.
- 🗄️ **Legacy reference clients** — plaintext Worker/D1 sync handlers (UI-unreachable), macOS tracker agent, Chrome MV3 extension under `mobile/clients/`.
- ❌ **No widgets today** — CHANGELOG v1.1.0 advertised Home-Screen widgets; none exist in current mobile source (docs drift — see §12).

## 10. Browser extension (Chromium/Firefox/Safari)

- ✅ **Visit streaming** — webNavigation + tabs listeners, 1.5 s dedupe, durable offline queue (2 000 items / 7 days, exponential backoff 30 s→60 min), loopback POST with protocol header, gray badge when app unreachable.
- ✅ **Blocking enforcement client** — server-decided verdicts trigger BLOCK badge + redirect to bundled interstitial with live countdown (timed) or "until toggled off" copy; tab-reuse race guard.
- ✅ **Per-browser packaging** — Chromium MV3; Firefox byte-identical assets synced by CI-guarded script (+ gecko ids, min versions, browsingActivity disclosure); Safari app-extension wrapper with entitlements + no-op handler; Chromium native-messaging host manifest preserved as alternative transport.
- ℹ️ Extension v0.2.0; port 52781 is the app↔extension contract.

## 11. Platform, distribution & infrastructure

- ✅ **macOS app platform features** — menu bar extra (today's total, active blocks countdown, top 5, 60 s refresh) with three label styles; four visibility modes (Dock+Menu Bar / Menu Bar Only / Dock Only / Hidden); ⌘1–⌘7 navigation shortcuts; ⇧⌘T/W/M/Y range shortcuts; granularity + date navigator toolbar; global Mac/Web/iOS source filter; Discord invite toast; demo-mode banner; selectable background refresh cadence; restart-from-settings; 8 color themes × dark/light/system; short-name vs bundle-ID display; localized in 12 languages (609 strings).
- ✅ **Permissions model** — Full Disk Access (browser DBs), Accessibility + Input Monitoring (opt-in input tracking), AppleEvents (path blocks), network-server entitlement (loopback), admin authorization (blocking helper only), iCloud/CloudKit entitlements.
- ✅ **Distribution** — direct sales via timemd.app; Developer ID signing + notarization; Sparkle EdDSA-signed appcast auto-updates; R2 release bucket delivery; Makefile release pipeline (`release-mac`, `sign-update`, appcast template); GitHub Actions CI + isolated site publishing + LLM-wiki release workflow.
- ✅ **Website** — marketing portal (10 sections, launch-countdown pricing, screenshot carousel light/dark, FAQ), 20-page docs hub, blog, interactive Visualizations Studio mirroring the Obsidian plugin renderer, generated SEO route tree (visualizations × palettes × filters with OG images + JSON-LD + sitemap injection), privacy/terms pages, theme switcher re-swapping screenshots, fail-closed Web Analytics gate.
- ✅ **Dev tooling** — SwiftLint/SwiftFormat, regression + unit test suites (CLI commands, policy engine, enforcers, sync, export adapters), vitest suite for sync worker with in-memory D1 shim, mobile device-test harness (iOS devicectl / Android adb runners with privacy-redacted result schema), visualization bundle/SEO/OG pipelines, Firefox-sync drift guard.

## 12. Documentation gaps & drift found during this audit

Resolution status after the 2026-08 cleanup pass:

1. ✅ **FIXED — knowledgeC claim was stale** — README and docs/PRIVACY.md now describe the real sources (direct NSWorkspace observation + browser history DBs + optional extension feed); no living doc claims knowledgeC ingestion.
2. ✅ **VERIFIED — no widget claims in living docs** — widget mentions exist only in CHANGELOG history (v1.1.0), which is preserved as a historical record; current README/mobile README make no widget claims.
3. ✅ **FIXED — skill SQL templates** — `skills/timemd-cli-input` now uses `ts` (unixepoch) / `kind` and `skills/timemd-cli-sql` uses `usage.title`, matching the actual schemas.
4. ✅ **FIXED — README mislabeled `SCREENTIME_DB_PATH`** — now described as overriding the normalized `screentime.db`, including the `TIMEMD_ALLOW_SCREENTIME_DB_PATH=1` gate.
5. ✅ **FIXED — unreachable feature surface removed** — all hidden views deleted (see §3); docs no longer need to explain them.
6. ✅ **VERIFIED — MCP server references** — none remain in README/docs/skills; CHANGELOG mentions retained as history.
7. ⚠️ **OPEN — site/backend price sync** — launch-price deadline is duplicated between `script.js` and `cloudflare/lib/stripe.js` (manual sync hazard); needs a single source of truth.

## 13. Suggested featureset structure for docs management

```
Featureset
├── Track          (app tracking · browser history · archive · extension feed · input tracking · Herdr)
├── Analyze        (overview · details · projects/rules/categories · reports · legacy views)
├── Intervene      (block policies · domain/app/path enforcement · extension interstitial)
├── Export         (formats · sections · presets · schedules · auto-export · external APIs)
├── Sync           (iCloud device sync · deferred Android relay)
├── Automate       (CLI · SQL mode · agent skills · snapshot JSON)
├── Companion      (iOS app · Screen Time bridge · digests · mock mode)
├── Monetize       (trials · licenses · downloads · funnel analytics)
└── Platform       (permissions · theming/i18n · menu bar/visibility · updates · docs site)
```

Each leaf above maps to sections in the component inventories in `docs/features/`, which carry file-level evidence and per-feature tables suitable for one-doc-per-feature derivation.
