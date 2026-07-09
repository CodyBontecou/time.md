# ScrollCost

ScrollCost turns daily social scrolling into a money number: time spent × your hourly value. The app uses Vercel’s Geist design tokens for a clean, high-contrast React Native interface and schedules an end-of-day digest notification.

## Run

```bash
npm install
npm run start
```

Expo Go uses the mock provider because custom native modules are not loaded there. To test real screen-time reads, create a development build:

```bash
npx expo prebuild
npx expo run:android
# or
npx expo run:ios
```

For iOS physical-device Debug builds, ScrollCost embeds a fallback JS bundle by default. This prevents the common React Native crash `No script URL provided` when the app is launched without Metro running. If you want the normal Metro-only Debug behavior, build with `SCROLLCOST_EMBED_DEBUG_BUNDLE=0`.

## What is implemented

- Daily dashboard with total tracked minutes and money spent scrolling
- Per-app and per-website tracking rows for Reddit, Instagram, Facebook, TikTok, WhatsApp, X, YouTube, Safari, and common social domains
- Hourly value, currency, daily time budget, and notification-time settings
- End-of-day digest scheduling
- Native screen-time provider selection with mock fallback for Expo Go
- Android `UsageStatsManager` foreground-event aggregation after Usage Access is granted
- Android native alarm receiver that recalculates the day’s live usage at notification time
- Browser history import for CSV, JSON, HTML, and text exports, with domain matching and per-visit time estimation
- Cloudflare Worker + D1 sync backend for Mac and Chrome usage totals
- macOS foreground-app tracker in `clients/macos-tracker`
- Chrome active-domain tracker extension in `clients/chrome-extension`
- iOS `FamilyControls` authorization and iOS 26.4+ `DeviceActivityData` reads across all Screen Time shared Apple devices when Screen Time data access is granted
- Detailed Screen Time JSON export from the iOS app, including target totals, source breakdowns, and raw hourly app/domain DeviceActivity rows when available

## Native screen-time module

The native module lives in `modules/scrollcost-screen-time` and is autolinked by Expo prebuild.

- **Android:** declares `android.permission.PACKAGE_USAGE_STATS`, opens the Usage Access settings panel, then reads `UsageEvents` for configured package names such as `com.reddit.frontpage` and `com.instagram.android`. The daily digest uses a native `AlarmManager` receiver, so the notification body is recalculated from same-day foreground events when the alarm fires. If browser history was imported before scheduling, those imported web minutes are included too.
- **iOS:** adds the `com.apple.developer.family-controls` and `com.apple.developer.family-controls.app-and-website-usage` entitlements and requests Family Controls authorization. Exact app/domain durations require iOS 26.4+ with Screen Time data access (`approvedWithDataAccess`). The DeviceActivity query includes all Screen Time shared Apple devices (`DeviceActivityFilter.Devices.all`), so usage on an iPad signed into the same Apple Account can count in the iPhone app when Screen Time → Share Across Devices is enabled. Older/basic approvals are shown as “iOS Limited”. Dynamic background digest notifications on iOS still require adding a `DeviceActivityMonitor` extension; until then, iOS falls back to the Expo local notification path. The **Export Screen Time JSON** card writes a shareable on-device JSON file with current target totals, browser-history/cloud source breakdowns, and raw hourly DeviceActivity rows (`application` and `webDomain`) when the device has data access.
- **Websites:** iOS DeviceActivity data can include web-domain activity when available. Android does not expose per-domain browser usage through UsageStats. The app supports explicit browser-history import and Chrome extension sync: users can choose CSV, JSON, HTML, or text exports from Chrome, Safari, Google Takeout, or another browser source, or run the Chrome tracker for active-tab totals. ScrollCost filters dated exports to today, matches configured domains, and estimates minutes by capping gaps between visits.
- **Mac + Chrome sync:** Desktop clients post full daily totals to Cloudflare D1 keyed by an anonymous sync token. The iOS app pulls those totals and merges them into each target's cloud minutes.

## Cloud sync for Mac + Chrome

This repo now includes a minimal Cloudflare backend and two desktop clients:

- `cloudflare/` — Worker API backed by D1. It exposes `POST /v1/sync-tokens`, `POST /v1/usage/daily`, and `GET /v1/usage/daily?date=YYYY-MM-DD`.
- `clients/macos-tracker/` — SwiftPM helper that watches the foreground macOS app via `NSWorkspace` and syncs daily totals.
- `clients/chrome-extension/` — Manifest V3 extension that tracks active tab time for configured domains and syncs daily totals.

Setup:

```bash
npm run cf:d1:create
# Put the returned database_id in cloudflare/wrangler.toml
npm run cf:d1:migrate:remote
npm run cf:deploy
```

Then enter the deployed Worker URL in the app's **Cloud Sync** card, create a sync token, and paste the same URL/token into the Mac tracker and Chrome extension. Once configured, the iOS app automatically pulls Cloudflare totals when it opens, when it returns to the foreground, and every two minutes while active; **Pull Cloud Usage** remains as a manual debug button.

Run the macOS tracker locally:

```bash
SCROLLCOST_API_URL=https://scrollcost-api.<subdomain>.workers.dev \
SCROLLCOST_SYNC_TOKEN=<token-from-ios> \
npm run macos:tracker
```

Install it as an automatic login/background agent:

```bash
clients/macos-tracker/install-launch-agent.sh \
  https://scrollcost-api.<subdomain>.workers.dev \
  <token-from-ios>
```

Load the Chrome extension from `clients/chrome-extension` via `chrome://extensions` → Developer mode → Load unpacked. The extension tracks active matched tabs and auto-syncs on its alarm interval; **Sync now** remains as a manual debug button.

## Browser history import

Use the new **Browser History → Import Browser History** card in the app. Supported inputs:

- JSON arrays or Google Takeout-style objects with `url`, `title`, `time_usec`, `timestamp`, `date`, or duration fields
- CSV files with URL/date/duration columns
- HTML bookmark/history exports containing links
- Plain text files with URLs

If timestamps are present, only today’s visits are counted. If no timestamps are present, each matched URL is treated as a one-minute visit. Re-import history whenever you want the website portion of the daily digest refreshed.

## Important iOS signing note

Family Controls and Family Controls App and Website Usage are restricted Apple entitlements. The app must be signed by a team/provisioning profile that includes both entitlements; otherwise iOS may only return “iOS Limited” after the permission prompt or fail signing. If you previously granted the limited permission, reinstall the rebuilt app or revoke the old Screen Time approval before requesting access again. To include iPad/Mac/iPhone usage from the same Apple Account, turn on Screen Time → Share Across Devices on those devices.
