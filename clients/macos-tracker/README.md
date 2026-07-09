# ScrollCost macOS Tracker

SwiftPM command-line helper that tracks the foreground macOS app with `NSWorkspace`, persists daily totals locally, and syncs totals to the ScrollCost Cloudflare Worker.

It does **not** capture window titles, keystrokes, screenshots, or browser URLs. Use the Chrome extension for per-domain web tracking.

## Run

```bash
cd clients/macos-tracker
swift run ScrollCostMacTracker \
  --api-url https://scrollcost-api.<subdomain>.workers.dev \
  --token <sync-token-from-ios>
```

Environment variables also work:

```bash
SCROLLCOST_API_URL=https://scrollcost-api.<subdomain>.workers.dev \
SCROLLCOST_SYNC_TOKEN=<sync-token-from-ios> \
swift run ScrollCostMacTracker
```

The helper stores a stable device id in `UserDefaults` and usage totals in `~/Library/Application Support/ScrollCostMacTracker/usage.json`.

## Run automatically on login

```bash
clients/macos-tracker/install-launch-agent.sh \
  https://scrollcost-api.<subdomain>.workers.dev \
  <sync-token-from-ios>
```

This builds a release binary, copies it into `~/Library/Application Support/ScrollCostMacTracker/`, stores config in `config.json` with `0600` permissions, and installs a `LaunchAgent` that starts at login and restarts if it exits.

Logs:

```bash
tail -30 ~/Library/Application\ Support/ScrollCostMacTracker/launchd.out.log
tail -30 ~/Library/Application\ Support/ScrollCostMacTracker/launchd.err.log
```

Uninstall:

```bash
clients/macos-tracker/uninstall-launch-agent.sh
```
