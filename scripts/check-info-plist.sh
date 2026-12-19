#!/usr/bin/env bash
# Verifies the plist used by the macOS app target declares the permission
# usage descriptions. Pass a built .app as $1 to check the bundled plist too.
set -euo pipefail
cd "$(dirname "$0")/.."
KEYS=(NSInputMonitoringUsageDescription NSAccessibilityUsageDescription)
fail=0
check() {
  for k in "${KEYS[@]}"; do
    v=$(/usr/libexec/PlistBuddy -c "Print :$k" "$1" 2>/dev/null || plutil -extract "$k" raw "$1" 2>/dev/null || true)
    if [ -z "$v" ]; then echo "MISSING $k in $1"; fail=1; fi
  done
}
# App target must point at the root Info.plist
grep -q 'INFOPLIST_FILE = Info.plist;' time.md.xcodeproj/project.pbxproj || { echo "INFOPLIST_FILE != Info.plist"; fail=1; }
check Info.plist
[ $# -ge 1 ] && check "$1/Contents/Info.plist"
exit $fail
