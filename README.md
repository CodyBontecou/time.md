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
- iOS `FamilyControls` authorization and iOS 26.4+ `DeviceActivityData` reads when Screen Time data access is granted

## Native screen-time module

The native module lives in `modules/scrollcost-screen-time` and is autolinked by Expo prebuild.

- **Android:** declares `android.permission.PACKAGE_USAGE_STATS`, opens the Usage Access settings panel, then reads `UsageEvents` for configured package names such as `com.reddit.frontpage` and `com.instagram.android`. The daily digest uses a native `AlarmManager` receiver, so the notification body is recalculated from same-day foreground events when the alarm fires. If browser history was imported before scheduling, those imported web minutes are included too.
- **iOS:** adds the `com.apple.developer.family-controls` and `com.apple.developer.family-controls.app-and-website-usage` entitlements and requests Family Controls authorization. Exact app/domain durations require iOS 26.4+ with Screen Time data access (`approvedWithDataAccess`). Older/basic approvals are shown as “iOS Limited”. Dynamic background digest notifications on iOS still require adding a `DeviceActivityMonitor` extension; until then, iOS falls back to the Expo local notification path.
- **Websites:** iOS DeviceActivity data can include web-domain activity when available. Android does not expose per-domain browser usage through UsageStats. The app now supports explicit browser-history import instead: users can choose CSV, JSON, HTML, or text exports from Chrome, Safari, Google Takeout, or another browser source. ScrollCost filters dated exports to today, matches configured domains, and estimates minutes by capping gaps between visits.

## Browser history import

Use the new **Browser History → Import Browser History** card in the app. Supported inputs:

- JSON arrays or Google Takeout-style objects with `url`, `title`, `time_usec`, `timestamp`, `date`, or duration fields
- CSV files with URL/date/duration columns
- HTML bookmark/history exports containing links
- Plain text files with URLs

If timestamps are present, only today’s visits are counted. If no timestamps are present, each matched URL is treated as a one-minute visit. Re-import history whenever you want the website portion of the daily digest refreshed.

## Important iOS signing note

Family Controls and Family Controls App and Website Usage are restricted Apple entitlements. The app must be signed by a team/provisioning profile that includes both entitlements; otherwise iOS may only return “iOS Limited” after the permission prompt or fail signing. If you previously granted the limited permission, reinstall the rebuilt app or revoke the old Screen Time approval before requesting access again.
