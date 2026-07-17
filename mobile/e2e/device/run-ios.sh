#!/usr/bin/env bash
set -euo pipefail

BUNDLE_ID="${TIMEMD_IOS_BUNDLE_ID:-com.bontecou.time.md.mobile}"
DEVICE="${IOS_UDID:-}"
TIMEOUT_SECONDS="${DEVICE_TEST_TIMEOUT_SECONDS:-120}"
TEST_CLOUDKIT=1

while (($#)); do
  case "$1" in
    --device) DEVICE="${2:-}"; shift 2 ;;
    --bundle-id) BUNDLE_ID="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT_SECONDS="${2:-}"; shift 2 ;;
    --skip-cloudkit) TEST_CLOUDKIT=0; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 64 ;;
  esac
done

if [[ -z "$DEVICE" ]]; then
  echo "Pass --device <UDID-or-name> or set IOS_UDID." >&2
  exit 64
fi
command -v xcrun >/dev/null || { echo "xcrun is required." >&2; exit 69; }
command -v node >/dev/null || { echo "node is required." >&2; exit 69; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_ID="ios-$(node -e "process.stdout.write(require('node:crypto').randomUUID())")"
RESULT_DIR="${TMPDIR:-/tmp}/timemd-device-integration"
RESULT_FILE="$RESULT_DIR/$RUN_ID.json"
CANDIDATE_FILE="$RESULT_DIR/$RUN_ID.candidate.json"
mkdir -p "$RESULT_DIR"
rm -f "$RESULT_FILE" "$CANDIDATE_FILE"

URL="timemd://integration-test/run?runId=$RUN_ID&cloudKit=$TEST_CLOUDKIT"
echo "Launching privacy-redacted iOS device integration run $RUN_ID"

xcrun devicectl device process launch \
  --device "$DEVICE" \
  --terminate-existing \
  --payload-url "$URL" \
  --timeout 30 \
  "$BUNDLE_ID" >/dev/null

started_at=$SECONDS
while ((SECONDS - started_at < TIMEOUT_SECONDS)); do
  rm -f "$CANDIDATE_FILE"
  if xcrun devicectl device copy from \
      --device "$DEVICE" \
      --source "Documents/timemd-integration-result.json" \
      --destination "$CANDIDATE_FILE" \
      --domain-type appDataContainer \
      --domain-identifier "$BUNDLE_ID" \
      --timeout 10 \
      --quiet >/dev/null 2>&1; then
    if RUN_ID="$RUN_ID" CANDIDATE_FILE="$CANDIDATE_FILE" node -e '
      const fs = require("node:fs");
      try {
        const value = JSON.parse(fs.readFileSync(process.env.CANDIDATE_FILE, "utf8"));
        process.exit(value.runId === process.env.RUN_ID ? 0 : 1);
      } catch { process.exit(1); }
    '; then
      mv "$CANDIDATE_FILE" "$RESULT_FILE"
      validator_args=(--file "$RESULT_FILE" --run-id "$RUN_ID" --platform ios)
      if [[ "$TEST_CLOUDKIT" == "1" ]]; then
        validator_args+=(--require-cloudkit)
      fi
      node "$SCRIPT_DIR/validate-result.mjs" "${validator_args[@]}"
      echo "Redacted result: $RESULT_FILE"
      exit 0
    fi
  fi
  sleep 2
done

echo "Timed out waiting for the iOS result file after ${TIMEOUT_SECONDS}s." >&2
echo "Confirm the app is a signed Debug build, the device is unlocked, and Screen Time permission has already been granted." >&2
exit 124
