# time.md — Browser Extension & Website Feature Inventory

Read-only exploration of `/Users/codybontecou/dev/time.md`, scoped to `browser-extension/`, `site/`, `VISUALIZATION_BUNDLE.md`, and the `Makefile`.

---

## 1. Browser Extension ("time.md browser bridge" v0.2.0)

### 1.1 What it is
A single WebExtensions MV3 extension, branded **"time.md browser bridge"**, whose sole job is to **stream URL visits to the time.md macOS app over loopback HTTP** for (a) real-time web-history analytics and (b) **website blocking enforcement**. It performs no analytics itself and uploads nothing to any remote server — all traffic goes to `http://127.0.0.1:52781/v1/url-access`.

### 1.2 Chromium variant (`browser-extension/chromium/`)
Files: `manifest.json` (15 lines), `service_worker.js` (257), `blocked.html` (40), `blocked.js` (29).

**manifest.json**
- MV3; module service worker at root.
- Permissions: `alarms`, `storage`, `tabs`, `webNavigation`.
- Host permissions: `http://*/*`, `https://*/*` (to read tab URLs/titles) + `http://127.0.0.1:52781/*` (loopback POST).
- Toolbar action with title only (no popup).

**service_worker.js — activity capture pipeline**
- Listens to `webNavigation.onCommitted`, `webNavigation.onHistoryStateUpdated` (top frame only, `frameId === 0`), and `tabs.onUpdated` (URL change or `complete` status) → dedupes per `tabId:url` within a 1500 ms window (`recentEvents` Map, 30 s GC).
- Builds event payloads: `{ type: 'urlAccess', eventId: UUID, url, title, browser, tabId, frameId, occurredAt }`. Browser name detected from the extension URL scheme (`moz-extension:` → Firefox, `safari-web-extension:` → Safari, else Chromium).
- **Durable offline queue**: events persisted in `storage.local` under `timemd.pendingUrlEvents.v1`; capped at 2 000 entries / 7 days age; serialized mutations via promise chain; exponential backoff retry alarm (`timemd.flushUrlEvents`) from 30 s up to 60 min max with jitter; flush on startup/install/alarm/load.
- POSTs JSON with header `X-TimeMd-Protocol: 1`; drops events on permanent rejections (400/413/415); shows a gray `…` toolbar badge when the app is unreachable.

**Blocking enforcement (server-driven, not declarativeNetRequest)**
- The loopback response decides policy. If `response.action === 'block' && response.targetDomain`:
  - Sets an amber `BLOCK` action badge (`#D97706`); logs whether the block is permanent ("until toggled off") or timed with remaining seconds.
  - Redirects the originating tab to the bundled `blocked.html` via query params (`domain`, `permanent`, `remaining`, `until`). Safety check: verifies the tab's current URL still matches the event URL before redirecting (guards against Chromium tab reuse races). Clears the badge otherwise.

**blocked.html / blocked.js — blocked interstitial**
- Brutalist monospace card page ("Blocked by time.md"), light/dark aware via `color-scheme`.
- `blocked.js` reads query params: shows the domain; for timed blocks renders a live countdown `m:ss remaining` ticking each second until zero, then "Unlocked — refresh the original tab to continue."; for permanent blocks shows "Blocked until you turn it off in time.md."

### 1.3 Firefox variant (`browser-extension/firefox/`)
- **Byte-identical copies** of `service_worker.js`, `blocked.html`, `blocked.js` from the chromium folder (verified by `diff`; kept in sync by `scripts/sync-firefox-extension.mjs`, exposed as npm scripts `browser:firefox:sync` / `browser:firefox:check`).
- Own `manifest.json`: same permissions/host permissions but background declared as `background.scripts` (Firefox style), plus:
  - `gecko.id`: `browser-bridge@timemd.app`
  - `strict_min_version`: 140.0 (desktop), gecko_android min 142.0
  - `data_collection_permissions.required: ["browsingActivity"]` (newer Mozilla data-disclosure requirement).

### 1.4 Safari variant (`browser-extension/safari/`)
- Same MV3 manifest shape as Firefox (`background.scripts`), no gecko keys.
- Native app-extension wrapper required by Safari:
  - `Info.plist`: XPC bundle (`CFBundlePackageType: XPC!`), principal class `SafariWebExtensionHandler`, human-readable description "Sends browser visits locally to time.md for web-history analytics and website blocking." Version strings injected via build settings (`MARKETING_VERSION` etc.).
  - `SafariWebExtension.entitlements`: App Sandbox enabled + outgoing network client (needed for the loopback fetch).
  - `SafariWebExtensionHandler.swift`: minimal no-op handler that completes every request with no items — Safari demands a native principal class even though the extension talks only to the loopback HTTP endpoint, not native messaging.
- The macOS app side has `time.md/App/SafariWebExtensionSupport.swift` which tracks/displays Safari extension install status (`com.bontecou.time.md.SafariExtension` identifier).

### 1.5 Native messaging host (`browser-extension/native-host/chromium/`)
- Single manifest: `com.bontecou.time_md.blocking.json`
  - `type: "stdio"` Chrome native-messaging host manifest.
  - `path`: `/Applications/time.md.app/Contents/MacOS/time-md-native-messaging-host` (binary shipped inside the app bundle).
  - `allowed_origins`: `chrome-extension://REPLACE_WITH_EXTENSION_ID/` — placeholder, must be filled at install time with the actual extension ID.
  - Description: "optional browser extension bridge for real-time blocking URL events".
- Role per `site/docs/blocking.html`: the docs describe the extension bridge as **a low-latency URL signal for blocking-policy evaluation** — "not required for normal screen-time analytics, app blocking, or browser-history polling." If the bridge is absent, website access can still be inferred from local browser history polling (Full Disk Access path). The bridge never uploads browsing data anywhere off-machine. Note: the *active* transport in v0.2.0 code is loopback HTTP (port 52781); the native-host directory preserves the stdio host wiring option for Chromium installs.

### 1.6 Cross-browser summary

| Capability | Chromium | Firefox | Safari |
|---|---|---|---|
| URL visit capture (webNavigation + tabs) | ✅ | ✅ | ✅ |
| Loopback POST to app (127.0.0.1:52781) | ✅ | ✅ | ✅ |
| Durable retry queue | ✅ | ✅ | ✅ |
| Server-driven block + redirect interstitial | ✅ | ✅ | ✅ |
| BLOCK badge | ✅ | ✅ | ✅ |
| Native messaging host manifest shipped | ✅ (placeholder origin) | — | — |
| Store-specific metadata | — | gecko id/min versions, browsingActivity disclosure | Info.plist + entitlements + Swift handler |

---

## 2. Website (`site/`, deployed at timemd.app)

Static marketing/support site for **time.md — private, local-first macOS Screen Time analytics** ($5 48-hour soft-launch license, normally $19.99 one-time; free trial; macOS 14+; signed/notarized; Sparkle updates; Cloudflare Pages hosting with Pages Functions under `/api/*`).

### 2.1 `index.html` landing page sections (numbered narrative)
1. **Hero**: ticker bar of value props; headline "Your Mac's hours, accounted for"; privacy sub-line (local-first, no account, optional encrypted device sync, no in-app telemetry); **48-hour launch-offer banner with live countdown** (`data-launch-ends-at=2026-07-09T11:10:19Z`); Download button (`https://timemd.app/api/download-trial`) and Buy License CTA (`/api/create-checkout-session`); **auto-rotating 10-slide screenshot carousel** (Overview, Details, Projects, Rules, Blocking, Web History, Herdr, Reports, Export, Settings) with light/dark `<picture>` variants; stats strip (no telemetry, launch price, 0 telemetry SDKs, macOS 14+).
2. **01 / Portal (purchase)**: pricing panel + **checkout card** (trial checkout `/api/create-trial-checkout-session`, license checkout `/api/create-checkout-session`, countdown, license entitlement list incl. Sparkle updates and email support); 3-step purchase flow (Download → Trial → License).
3. **02 / Features grid**: Overview dashboard, calendar heatmap, top-apps breakdown, trends & patterns, distracting-hours weekday×hour heatmap, focus streaks, export anywhere (CSV/JSON/YAML/Markdown/Obsidian), local auto-save JSON snapshot + live auto-export.
4. **03 / How it works**: download ZIP → grant Full Disk Access (reads Apple Screen Time + browser history DBs locally) → report/filter/export.
5. **04 / Interface**: design-language section (Geist typography, app palette, tonal surfaces, product-first chrome).
6. **05 / Visual tour**: expandable screenshot grid (theme-aware light/dark captures).
7. **06 / Obsidian plugin**: promotes the Visualizations Studio (/visualizations/) and links to the Obsidian community plugin (`timemd-visualizor`).
8. **07 / Privacy**: local SQLite, no telemetry/analytics SDKs/crash reporters, no app account; only license/trial validation and update checks go online.
9. **08 / Use cases**: developers, freelancers, students, digital minimalists.
10. **09 / Docs cards**: Getting Started, Permissions, Export, Troubleshooting (links into `docs/`).
11. **10 / Buyer FAQ**: 10 `<details>` items (uploads? Full Disk Access why? browsers supported — Safari/Chrome/Firefox/Arc/Brave/Edge; not a subscription; macOS 14+; signed & notarized; offline behavior; vs Apple Screen Time; refunds/support email cody@isolated.tech; Stripe Checkout mechanics).
12. **CTA / Download** + footer (Docs, Blog, Visualizations, Privacy, Terms, Support).
- Includes gated **Cloudflare Web Analytics** beacon: loads only on production hosts AND only after an `/analytics-gate` fetch (fail-closed so excluded IPs are not tracked).

### 2.2 `script.js` marketing interactions
- Scroll-reveal via IntersectionObserver (respects `prefers-reduced-motion`); nav border on scroll.
- Seamless hero ticker (clone-until-filled, resize-aware).
- **Launch countdown engine**: drives all `[data-launch-countdown]` clocks; when expired flips every price label `$5`→`$19.99`, updates aria-labels, toggles `launch-offer-expired` on `<html>`. Deadline kept "in sync with cloudflare/lib/stripe.js".
- Smooth-scroll anchors; accessible expandable screenshot grids (role=button, Enter/Space/Escape).
- **Conversion funnel instrumentation**: session-scoped analytics IDs (`sessionStorage`), landing-path capture, UTM propagation; appends `as`/UTM params to download links; `sendBeacon`/fetch events (`checkout_cta_clicked`, `download_cta_clicked`, `checkout_session_create_failed`, `checkout_cancel_page_view`) to `/api/analytics`; checkout CTAs POST to Stripe-backed Pages Functions and redirect to `payload.url`; error status line with support email.
- Hero slideshow autoplay (4.5 s, pauses when hidden/reduced motion).

### 2.3 `theme.js` site theming
- `system | light | dark` preference persisted in `localStorage['timemd-theme']`; resolves system via `prefers-color-scheme`; sets `data-theme-preference` / `data-resolved-theme` / `color-scheme`.
- Injects icon three-button toggles into nav and footer; syncs `aria-pressed`; **re-swaps screenshot `<picture>` sources** so forced light/dark shows matching app screenshots even when overriding OS theme; listens to OS scheme changes.

### 2.4 Docs hub (`site/docs/` — 20 pages)
Index + topical guides (titles):
- **index** — docs hub
- **getting-started** — install, onboarding, trial/license activation, Full Disk Access, verify data flow
- **permissions** — why FDA / Accessibility / Input Monitoring / admin approval are requested
- **overview / details / review / reports** — per-screen guides for the app's dashboards
- **projects-rules** — projects and category-mapping rules
- **filters** — filters & date ranges
- **export** — CSV/JSON/YAML/Markdown/Obsidian, live auto-export, scheduled exports, API deliveries
- **web-history** — browser history capture/polling
- **blocking** — website/app/category blocking; includes (a) **privileged helper** section: admin-approved helper edits `/etc/hosts` marker block and manages pf anchor state; staging dir under Application Support; health diagnostics (healthy/degraded/broken), repair/uninstall semantics; (b) **optional Chromium browser-extension bridge** section (see §1.5)
- **input-tracking** — keyboard/mouse input tracking feature
- **cli** — `timemd` CLI installed to `~/.local/bin` for Terminal/scripts/coding-agent queries
- **privacy-local-data** — local-only data guarantees
- **troubleshooting**, **faq**, **changelog**, **support**

### 2.5 Blog (`site/blog/`)
- Index page: "time.md Blog | Product Notes and Local-First Time Analytics".
- One post: **track-screen-time-mac-markdown/** — "How to Track Screen Time on Mac and Save It as Markdown": sections cover what time.md tracks, permission setup without over-granting, reviewing before exporting, Markdown/Obsidian workflow, CSV/JSON/YAML alternatives, privacy notes, next steps. Has its own OG image.

### 2.6 Visualizations gallery (`site/visualizations/`)
- **Studio page** (`index.html`): interactive preview of the *real* Obsidian plugin renderer loaded from `assets/timemd-plugin-visualizations.js` (bundled from the external `obsidian-timemd` plugin repo — do-not-hand-edit, regenerate via `npm run visualizations:bundle`). Users pick a visualization block, switch palettes mirroring the plugin's `colorScheme` presets (`theme`, `time-md`, `monochrome`, `warm-console`, `graphite-violet`, `system`, `editor-dark`, `midnight`, `daybreak` — themselves mirroring `BrutalTheme.swift` app themes), preview with realistic sample data, and copy the exact `timemd` code fence for their vault.
- **SEO route tree**: crawlable share URLs shaped `/visualizations/{data-filter}/{visualization-id}/{palette}/`. Data filters × visualizations:
  - `overview-trends`: overview, total-time-stat, peak-day-stat, trend-chart, calendar-heatmap, contribution-heatmap, date-hour-heatmap, app-rhythm
  - `apps-categories`: top-apps, categories, category-balance
  - `sessions-details`: recent-sessions, transition-sankey, app-lanes, session-waterfall, fragmentation-scatter, day-archetypes
  - `projects-distribution`: projects, distribution
  - `web-history`: web-history-timeline, web-history-domains, web-history-activity
  - `reports-export`: period-comparison, report-app, report-category, report-day
  - `input-tracking`: input-stats, cursor-heatmap, typing-intensity, top-keys, top-words, input-activity
  - Each route directory contains per-palette subfolders (e.g. `overview/theme-colors/`, `.../midnight-colors/`, 9 palettes).
- Per VISUALIZATION_BUNDLE.md: `npm run visualizations:seo` mirrors the studio HTML into these nested dirs and injects per-page `<title>`, canonical, description, Open Graph/Twitter tags, and JSON-LD; OG images generated by headless-Chrome screenshots of the real renderer (`npm run visualizations:og[:sample]`, output `assets/visualization-og/{viz}/{palette}-dark-theme.png`); sitemap.xml updated automatically (33 visualization URLs present).

### 2.7 Purchase/legal/utility pages
- **success.html + success.js**: post-Stripe purchase confirmation; verifies `session_id` server-side via `GET /api/verify-checkout-session`, displays amount/email/session, reveals **activation key** with copy-to-clipboard, enables the download link only after payment verification.
- **trial-success.html (+js)**: trial setup confirmation; verifies Stripe trial session and returns user to the app "via deep link".
- **cancel.html**: static "NO CHARGE WAS MADE" recovery page; fires `checkout_cancel_page_view` analytics from script.js; links back to trial/license CTAs.
- **privacy.html**: 9-section Privacy Policy (overview, data collection, local storage, background processing, third-party services, purchase records, data export, children's privacy, changes).
- **terms.html**: Terms of Service (legal.css shared styling).
- **appcast.xml**: Sparkle feed for the macOS app (see §3).
- Misc: `sitemap.xml` (blog ×2, docs ×3, privacy/terms, 33 visualization routes), robots.txt, site.webmanifest, favicon set, `8a926e8ab7fd2421b65693f70a10e086.txt` (flat file containing its own name — domain-ownership verification token).

---

## 3. Update mechanism — Sparkle appcast

- `site/appcast.xml` is a **Sparkle RSS auto-update feed** for the macOS app (`title: time.md Updates`, link timemd.app). Currently 11 `<item>` entries; newest is **v3.0.7 (build 37)**, min macOS 14.0, enclosure `https://timemd.app/api/download-version?version=X` with byte length and `sparkle:edSignature` EdDSA signature per item. Release notes rendered as CDATA HTML (e.g. 3.0.7 multi-format manual exports; 3.0.6 blocking favicons).
- The `Makefile` documents the full release pipeline:
  - `release-mac`: xcodebuild archive → export → notarize (`notarytool submit --keychain-profile`) → staple → ditto ZIP `time.md-v$(VERSION)-macOS.zip`; instructs signing, GitHub release upload (triggers timemd.app publishing), copying appcast into `site/appcast.xml`.
  - `sign-update`: runs Sparkle `sign_update` to produce the edSignature to paste into appcast.xml.
  - `appcast-template`: prints a ready-to-fill `<item>` template.
  - Supporting targets: `build-mac`, `install-cli`/`uninstall-cli` (symlinks `timemd` CLI into `~/.local/bin`), `lint`/`format`/`check` (SwiftLint/SwiftFormat), `version`, `bump-build` (agvtool), `open`, `logs-mac`, `stats`, `clean`.

## 4. Notable cross-cutting facts
- Port **52781** is the contract between extension ↔ app ("Receive Chromium, Firefox, and Safari visits at 127.0.0.1:52781…" per RootSplitView.swift).
- Extension version 0.2.0 across all three browser targets; Firefox assets generated, never hand-edited.
- Site price/countdown deadline duplicated between frontend (`script.js`) and Cloudflare backend (`cloudflare/lib/stripe.js`) and must be kept in sync manually.
- Two distinct "blocking" mechanisms coexist: (1) system-wide hosts/pf privileged helper for website blocks, (2) the browser-extension loopback signal enabling instant per-tab redirect interstitials.
