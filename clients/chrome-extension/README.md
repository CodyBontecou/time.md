# ScrollCost Chrome Tracker

Manifest V3 extension that measures active time on configured social/news domains and pushes daily totals to the ScrollCost Cloudflare Worker.

## Load locally

1. Open `chrome://extensions`.
2. Enable **Developer mode**.
3. Click **Load unpacked** and choose `clients/chrome-extension`.
4. Open the extension popup and paste:
   - Worker URL, for example `https://scrollcost-api.<subdomain>.workers.dev`
   - Sync token created in the iOS app's **Cloud Sync** card

The extension tracks only the active tab while Chrome is focused and the system is not idle. It syncs totals to `POST /v1/usage/daily` with `source: "chrome"`.
