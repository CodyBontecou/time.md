#!/usr/bin/env bash
set -euo pipefail

PACKAGE_NAME="${TIMEMD_ANDROID_PACKAGE:-com.bontecou.timemd.mobile}"
DEVICE="${ANDROID_SERIAL:-}"
TIMEOUT_SECONDS="${DEVICE_TEST_TIMEOUT_SECONDS:-120}"
PROBE_SECONDS="${ANDROID_PROBE_SECONDS:-20}"
SKIP_METRO_CHECK=0
EXPECTED_IDENTIFIER=""

while (($#)); do
  case "$1" in
    --device) DEVICE="${2:-}"; shift 2 ;;
    --package) PACKAGE_NAME="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT_SECONDS="${2:-}"; shift 2 ;;
    --probe-seconds) PROBE_SECONDS="${2:-}"; shift 2 ;;
    --skip-metro-check) SKIP_METRO_CHECK=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 64 ;;
  esac
done

command -v adb >/dev/null || { echo "adb is required." >&2; exit 69; }
command -v node >/dev/null || { echo "node is required." >&2; exit 69; }
if [[ "$SKIP_METRO_CHECK" == "0" ]]; then
  command -v curl >/dev/null || { echo "curl is required for the Metro preflight." >&2; exit 69; }
fi
ADB=(adb)
if [[ -n "$DEVICE" ]]; then
  ADB+=( -s "$DEVICE" )
fi

"${ADB[@]}" get-state >/dev/null
if ! "${ADB[@]}" shell pm path "$PACKAGE_NAME" </dev/null | grep -q '^package:'; then
  echo "$PACKAGE_NAME is not installed on the selected Android device." >&2
  exit 69
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_ID="android-$(node -e "process.stdout.write(require('node:crypto').randomUUID())")"
RESULT_DIR="${TMPDIR:-/tmp}/timemd-device-integration"
RESULT_FILE="$RESULT_DIR/$RUN_ID.json"
CANDIDATE_FILE="$RESULT_DIR/$RUN_ID.candidate.json"
mkdir -p "$RESULT_DIR"
rm -f "$RESULT_FILE" "$CANDIDATE_FILE"

if [[ "$SKIP_METRO_CHECK" == "0" ]]; then
  if ! curl --silent --show-error --max-time 3 http://127.0.0.1:8081/status | grep -q 'packager-status:running'; then
    echo "Metro is not running on http://127.0.0.1:8081." >&2
    echo "Start it with 'npm run start' from mobile/ (or 'npm --prefix mobile run start' from the repo root), then rerun this test." >&2
    exit 69
  fi
fi

set +e
original_app_op="$("${ADB[@]}" shell appops get "$PACKAGE_NAME" GET_USAGE_STATS </dev/null 2>/dev/null | tr -d '\r')"
app_ops_status=$?
set -e
if [[ "$app_ops_status" -ne 0 ]]; then
  echo "Could not read the existing Usage Access app-op; no permission was changed." >&2
  exit 69
fi
case "$original_app_op" in
  *": allow"*) original_mode="allow" ;;
  *": deny"*) original_mode="deny" ;;
  *": ignore"*) original_mode="ignore" ;;
  *": foreground"*) original_mode="foreground" ;;
  *": default"*|*"No operations."*|"") original_mode="default" ;;
  *)
    echo "Unrecognized Usage Access app-op output; no permission was changed." >&2
    exit 69
    ;;
esac

usage_access_changed=0
reverse_added=0

# Invoked indirectly by trap.
# shellcheck disable=SC2329
restore_device_state() {
  if [[ "$usage_access_changed" == "1" ]]; then
    if ! "${ADB[@]}" shell appops set "$PACKAGE_NAME" GET_USAGE_STATS "$original_mode" </dev/null >/dev/null 2>&1; then
      echo "WARNING: failed to restore the original Usage Access mode '$original_mode'." >&2
    else
      local restored
      restored="$("${ADB[@]}" shell appops get "$PACKAGE_NAME" GET_USAGE_STATS </dev/null 2>/dev/null | tr -d '\r' || true)"
      case "$original_mode:$restored" in
        allow:*": allow"*|deny:*": deny"*|ignore:*": ignore"*|foreground:*": foreground"*|default:*": default"*|default:*"No operations."*|default:"") ;;
        *) echo "WARNING: Usage Access restoration could not be verified." >&2 ;;
      esac
    fi
  fi

  if [[ "$reverse_added" == "1" ]]; then
    "${ADB[@]}" reverse --remove tcp:8081 >/dev/null 2>&1 || true
  fi
}
trap restore_device_state EXIT

if [[ "$SKIP_METRO_CHECK" == "0" ]] && ! "${ADB[@]}" reverse --list | grep -q '[[:space:]]tcp:8081[[:space:]]tcp:8081$'; then
  "${ADB[@]}" reverse tcp:8081 tcp:8081 >/dev/null
  reverse_added=1
fi

usage_access_changed=1
"${ADB[@]}" shell appops set "$PACKAGE_NAME" GET_USAGE_STATS allow </dev/null >/dev/null
"${ADB[@]}" shell run-as "$PACKAGE_NAME" rm -f "files/timemd-integration-result.json" </dev/null >/dev/null 2>&1 || true

settings_component="$("${ADB[@]}" shell cmd package resolve-activity --brief -a android.settings.SETTINGS </dev/null 2>/dev/null | tr -d '\r' | tail -1)"
if [[ ! "$settings_component" =~ ^[A-Za-z0-9._]+/ ]]; then
  echo "Could not resolve the device's Android Settings activity." >&2
  exit 69
fi
EXPECTED_IDENTIFIER="${settings_component%%/*}"
echo "Creating a deterministic ${PROBE_SECONDS}s Android Settings usage probe."
"${ADB[@]}" shell am start -W -a android.settings.SETTINGS </dev/null >/dev/null
sleep "$PROBE_SECONDS"

URL="timemd://integration-test/run?runId=$RUN_ID&expectedIdentifier=$EXPECTED_IDENTIFIER"
echo "Launching privacy-redacted Android device integration run $RUN_ID"
"${ADB[@]}" shell am start -W \
  -a android.intent.action.VIEW \
  -d "$URL" \
  -p "$PACKAGE_NAME" </dev/null >/dev/null

started_at=$SECONDS
while ((SECONDS - started_at < TIMEOUT_SECONDS)); do
  rm -f "$CANDIDATE_FILE"
  if "${ADB[@]}" exec-out run-as "$PACKAGE_NAME" cat "files/timemd-integration-result.json" >"$CANDIDATE_FILE" 2>/dev/null; then
    if RUN_ID="$RUN_ID" CANDIDATE_FILE="$CANDIDATE_FILE" node -e '
      const fs = require("node:fs");
      try {
        const value = JSON.parse(fs.readFileSync(process.env.CANDIDATE_FILE, "utf8"));
        process.exit(value.runId === process.env.RUN_ID ? 0 : 1);
      } catch { process.exit(1); }
    '; then
      mv "$CANDIDATE_FILE" "$RESULT_FILE"
      node "$SCRIPT_DIR/validate-result.mjs" \
        --file "$RESULT_FILE" \
        --run-id "$RUN_ID" \
        --platform android \
        --require-probe
      echo "Redacted result: $RESULT_FILE"
      exit 0
    fi
  fi
  sleep 2
done

echo "Timed out waiting for the Android result file after ${TIMEOUT_SECONDS}s." >&2
echo "Confirm a Debug build is installed, the device is unlocked, and run-as is available." >&2
exit 124
