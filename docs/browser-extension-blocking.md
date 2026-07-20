# Browser extension bridge proof of concept

`time.md` can normally read local browser history databases. Browser-extension-only mode instead receives navigation events from Chromium, Firefox, and Safari over a loopback-only HTTP endpoint. The same event feeds website blocking and is stored in `web-history.db` for analytics.

## Status

- Supported browsers: Chromium-family browsers, Firefox 140+, and Safari on macOS 14+.
- Chromium source: `browser-extension/chromium/`.
- Firefox source: `browser-extension/firefox/`.
- Safari source and embedded app-extension target: `browser-extension/safari/` and `time.md Safari Extension`.
- Desktop endpoint: `http://127.0.0.1:52781/v1/url-access`.
- The listener starts after time.md's trial/license gate unlocks local app services.
- Extension events are archived in experimental extension-only mode; normal mode keeps its existing browser-database behavior.
- The previous native-messaging host template remains in `browser-extension/native-host/` for reference but is not used by this proof of concept.

## Enable extension-only collection

1. Build and launch the current time.md app.
2. Open **Settings → Web Browsers**.
3. Enable **Browser extensions only (experimental)**. This also enables the local web-history archive.
4. Install or enable at least one extension using the browser-specific instructions below.
5. Visit a few HTTP or HTTPS pages.
6. Open time.md's **Web History** view. It should show an **EXTENSION ONLY** badge and the new visits under the correct browser filter.

Extension-only mode disables browser-history prefetch, browser-database archive snapshots, favicon-database reads, and history-based website-block polling. Web History, overview cards, and exports query time.md's archive instead of Safari `History.db`, Chromium `History`, or Firefox `places.sqlite`.

## Chromium

1. Open `chrome://extensions` in Chrome, Arc, Brave, or Edge.
2. Enable Developer Mode.
3. Choose **Load unpacked** and select `browser-extension/chromium`.

The proof-of-concept package currently labels all Chromium-family events as Chrome. Product and profile identification will be added before wider distribution.

## Firefox

Firefox 140 or later is required so its built-in browsing-activity consent can be declared during installation.

1. Keep the shared files current with `npm run browser:firefox:sync`.
2. Open `about:debugging#/runtime/this-firefox`.
3. Choose **Load Temporary Add-on**.
4. Select `browser-extension/firefox/manifest.json`.
5. Accept the browsing-activity permission. Events still go only to the local time.md app.

A temporary add-on is removed when Firefox closes. Permanent distribution requires signing through Mozilla Add-ons; the same folder can be packaged for that flow later. Use `npm run browser:firefox:check` in CI to detect stale shared assets.

## Safari

The `time.md` Xcode target embeds a signed Safari Web Extension at:

```text
time.md.app/Contents/PlugIns/time.md Safari Extension.appex
```

1. Build and launch the `time.md` scheme so macOS registers the embedded extension.
2. In time.md, open **Settings → Web Browsers** and click **Open Safari Settings**.
3. Enable **time.md browser bridge** in Safari.
4. Grant website access for all websites so navigation analytics and blocking work consistently.

Safari extensions cannot be enabled programmatically and are not loaded from a source folder. The user must enable the signed extension and grant website access in Safari.

## Delivery behavior

Every event gets an ID before it is placed in the browser's extension-local storage. The extension posts the oldest queued event first and removes it only after time.md returns a successful HTTP response. Network and server failures retry through WebExtensions alarms with bounded exponential backoff.

The queue is capped at 2,000 events and seven days. A delayed event is archived but does not start a blocking cooldown. This prevents browsing performed while time.md was closed from unexpectedly triggering a block after the app relaunches.

Example request:

```json
{
  "type": "urlAccess",
  "eventId": "66aa9839-f737-4d87-bd40-4426f8dd4f45",
  "url": "https://www.reddit.com/r/swift",
  "title": "Swift",
  "browser": "Firefox",
  "tabId": 42,
  "frameId": 0,
  "occurredAt": 1784304000.0
}
```

Successful responses retain the existing bridge shape:

```json
{
  "version": 1,
  "action": "allow | block | ignored | invalid",
  "targetDomain": "reddit.com",
  "blockedUntil": 1784304060.0,
  "remainingSeconds": 60,
  "reason": "Access allowed; cooldown scheduled."
}
```

The `(ingest_source, source_event_id)` index in `web-history.db` makes a retry idempotent if SQLite committed but the HTTP response was lost. Sources are recorded separately as `extension.chrome`, `extension.firefox`, and `extension.safari`.

## Security and privacy boundaries

- The server binds to numeric `127.0.0.1`, never a LAN interface.
- Only one POST endpoint exists; browser history cannot be queried or deleted over loopback.
- Requests require an HTTP(S) URL, JSON content type, protocol header, bounded body, loopback Host header, and a valid `chrome-extension`, `moz-extension`, or `safari-web-extension` Origin.
- URLs and titles are stored only in time.md's local `web-history.db`.
- Incognito/private browsing access still requires explicit browser permission.
- A hostile website cannot pass the Origin/CORS checks. A separate local process can forge HTTP headers, so a production version must add explicit pairing with a Keychain-backed secret.
