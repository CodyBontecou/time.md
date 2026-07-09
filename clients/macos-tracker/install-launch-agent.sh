#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
API_URL="${SCROLLCOST_API_URL:-${1:-}}"
SYNC_TOKEN="${SCROLLCOST_SYNC_TOKEN:-${2:-}}"
SYNC_INTERVAL="${SCROLLCOST_SYNC_INTERVAL:-60}"
APP_SUPPORT="$HOME/Library/Application Support/ScrollCostMacTracker"
BIN="$APP_SUPPORT/ScrollCostMacTracker"
CONFIG="$APP_SUPPORT/config.json"
LOG_OUT="$APP_SUPPORT/launchd.out.log"
LOG_ERR="$APP_SUPPORT/launchd.err.log"
PLIST="$HOME/Library/LaunchAgents/tech.isolated.scrollcost.macos-tracker.plist"
LABEL="tech.isolated.scrollcost.macos-tracker"

if [[ -z "$API_URL" || -z "$SYNC_TOKEN" ]]; then
  cat >&2 <<'USAGE'
Usage:
  clients/macos-tracker/install-launch-agent.sh <worker-url> <sync-token>

Or set:
  SCROLLCOST_API_URL
  SCROLLCOST_SYNC_TOKEN
  SCROLLCOST_SYNC_INTERVAL=60
USAGE
  exit 1
fi

mkdir -p "$APP_SUPPORT" "$HOME/Library/LaunchAgents"

swift build --package-path "$ROOT/clients/macos-tracker" -c release
cp "$ROOT/clients/macos-tracker/.build/release/ScrollCostMacTracker" "$BIN"
chmod 700 "$BIN"

CONFIG_PATH="$CONFIG" API_URL="$API_URL" SYNC_TOKEN="$SYNC_TOKEN" SYNC_INTERVAL="$SYNC_INTERVAL" python3 - <<'PY'
import json
import os
from pathlib import Path
path = Path(os.environ["CONFIG_PATH"])
path.write_text(json.dumps({
    "apiUrl": os.environ["API_URL"].rstrip("/"),
    "syncToken": os.environ["SYNC_TOKEN"],
    "syncInterval": float(os.environ["SYNC_INTERVAL"]),
}, indent=2) + "\n")
os.chmod(path, 0o600)
PY

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$LOG_OUT</string>
  <key>StandardErrorPath</key>
  <string>$LOG_ERR</string>
</dict>
</plist>
PLIST
chmod 600 "$PLIST"

touch "$LOG_OUT" "$LOG_ERR"
launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl kickstart -k "gui/$(id -u)/$LABEL"

echo "Installed and started $LABEL"
echo "Config: $CONFIG"
echo "Logs: $LOG_OUT and $LOG_ERR"
