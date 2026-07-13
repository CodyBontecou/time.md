#!/usr/bin/env bash
set -euo pipefail

PLIST="$HOME/Library/LaunchAgents/tech.isolated.scrollcost.macos-tracker.plist"
LABEL="tech.isolated.scrollcost.macos-tracker"
launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
rm -f "$PLIST"
echo "Uninstalled $LABEL"
