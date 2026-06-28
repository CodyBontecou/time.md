#!/usr/bin/env bash
set -euo pipefail

# Seed a macOS Tart VM with local demo state for time.md:
# - marks onboarding complete
# - stores a mock paid activation in UserDefaults + Keychain
# - creates a normalized screentime.db with representative app/web/media rows
#
# Run inside the guest VM as the logged-in user:
#   scripts/seed-tart-time-md-demo.sh

BUNDLE_ID="${TIME_MD_BUNDLE_ID:-com.bontecou.time.md}"
APP_SUPPORT_DIR="${HOME}/Library/Application Support/time.md"
DB_PATH="${APP_SUPPORT_DIR}/screentime.db"
KEYCHAIN_SERVICE="com.bontecou.time.md.activation"
MOCK_KEY="${TIME_MD_MOCK_ACTIVATION_KEY:-TMD-DEMO-DEMO-DEMO-DEMO-DEMO}"
MOCK_DEVICE_ID="${TIME_MD_MOCK_DEVICE_ID:-tart-demo-device}"

mkdir -p "${APP_SUPPORT_DIR}"

# Reset app gate state to deterministic demo values.
defaults write "${BUNDLE_ID}" hasCompletedMacOnboarding -bool true
defaults delete "${BUNDLE_ID}" timeMdTrialActivationMetadata >/dev/null 2>&1 || true

/usr/bin/swift - "${BUNDLE_ID}" <<'SWIFT'
import Foundation

struct LicenseActivationMetadata: Codable {
    var licenseID: String
    var activationKeyPreview: String
    var stripeSessionID: String?
    var status: String
    var activatedAt: Date
    var lastValidatedAt: Date
}

let bundleID = CommandLine.arguments[1]
let metadata = LicenseActivationMetadata(
    licenseID: "tart-demo-license",
    activationKeyPreview: "TMD-DEMO…DEMO",
    stripeSessionID: "cs_tart_demo",
    status: "active",
    activatedAt: Date(),
    lastValidatedAt: Date()
)
let data = try JSONEncoder().encode(metadata)
UserDefaults.standard.set(data, forKey: "timeMdLicenseActivationMetadata")
UserDefaults.standard.synchronize()
let defaults = UserDefaults(suiteName: bundleID)!
defaults.set(data, forKey: "timeMdLicenseActivationMetadata")
defaults.removeObject(forKey: "timeMdTrialActivationMetadata")
defaults.set(true, forKey: "hasCompletedMacOnboarding")
defaults.synchronize()
SWIFT

# Mirror the activation key/device ID into the same Keychain service the app uses.
security delete-generic-password -s "${KEYCHAIN_SERVICE}" -a activation-key >/dev/null 2>&1 || true
security delete-generic-password -s "${KEYCHAIN_SERVICE}" -a trial-token >/dev/null 2>&1 || true
security delete-generic-password -s "${KEYCHAIN_SERVICE}" -a device-id >/dev/null 2>&1 || true

TRUSTED_APP_EXE="${TIME_MD_APP_EXE:-}"
if [[ -z "${TRUSTED_APP_EXE}" ]]; then
  TRUSTED_APP_EXE=$(ls -dt "${HOME}"/Library/Developer/Xcode/DerivedData/time.md-*/Build/Products/Debug/time.md.app/Contents/MacOS/time.md 2>/dev/null | head -1 || true)
fi

if [[ -n "${TRUSTED_APP_EXE}" && -x "${TRUSTED_APP_EXE}" ]]; then
  security add-generic-password -U -s "${KEYCHAIN_SERVICE}" -a activation-key -w "${MOCK_KEY}" -T "${TRUSTED_APP_EXE}" >/dev/null
  security add-generic-password -U -s "${KEYCHAIN_SERVICE}" -a device-id -w "${MOCK_DEVICE_ID}" -T "${TRUSTED_APP_EXE}" >/dev/null
  echo "Trusted Keychain access for ${TRUSTED_APP_EXE}"
else
  # Fallback for a disposable automation VM when the app has not been built yet.
  security add-generic-password -A -U -s "${KEYCHAIN_SERVICE}" -a activation-key -w "${MOCK_KEY}" >/dev/null
  security add-generic-password -A -U -s "${KEYCHAIN_SERVICE}" -a device-id -w "${MOCK_DEVICE_ID}" >/dev/null
  echo "Trusted Keychain access for all apps (demo fallback; app executable not found)"
fi

# Build a normalized demo usage database. The app may add more indexes/triggers on launch.
rm -f "${DB_PATH}" "${DB_PATH}-wal" "${DB_PATH}-shm"
sqlite3 "${DB_PATH}" <<'SQL'
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS usage (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    app_name TEXT NOT NULL,
    duration_seconds REAL NOT NULL,
    start_time TEXT NOT NULL,
    stream_type TEXT NOT NULL DEFAULT 'app_usage',
    source_timestamp REAL,
    device_id TEXT,
    metadata_hash TEXT,
    url TEXT,
    title TEXT
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_usage_dedup_v2 ON usage(app_name, source_timestamp, stream_type);
CREATE INDEX IF NOT EXISTS idx_usage_start_time ON usage(start_time);
CREATE INDEX IF NOT EXISTS idx_usage_app_name ON usage(app_name);
CREATE INDEX IF NOT EXISTS idx_usage_stream_type ON usage(stream_type);
CREATE INDEX IF NOT EXISTS idx_usage_device_id ON usage(device_id);
SQL

python3 - "${DB_PATH}" <<'PY'
import datetime as dt
import sqlite3
import sys

path = sys.argv[1]
conn = sqlite3.connect(path)
cur = conn.cursor()
now = dt.datetime.now().replace(minute=0, second=0, microsecond=0)
apps = [
    ("Xcode", "com.apple.dt.Xcode", 95),
    ("Terminal", "com.apple.Terminal", 42),
    ("Safari", "com.apple.Safari", 38),
    ("Slack", "com.tinyspeck.slackmacgap", 27),
    ("Notes", "com.apple.Notes", 18),
    ("Figma", "com.figma.Desktop", 24),
]
web = [
    ("healthmd.app", "https://healthmd.app/dashboard", "Health.md patient dashboard", 22),
    ("timemd.app", "https://timemd.app/features", "time.md web history overview", 19),
    ("isolated.tech", "https://isolated.tech/apps", "isolated.tech apps", 17),
    ("isome.app", "https://isome.app/workspace", "Isome workspace", 14),
    ("voxmd.app", "https://voxmd.app/notes", "Vox.md notes", 12),
]
media = [("Music", "com.apple.Music", 30), ("QuickTime Player", "com.apple.QuickTimePlayerX", 16)]
source = 1_800_000_000.0
for day_offset in range(0, 10):
    day = now - dt.timedelta(days=day_offset)
    scale = 1.0 + ((day_offset % 4) * 0.12)
    for idx, (name, bundle, minutes) in enumerate(apps):
        start = day.replace(hour=9 + (idx % 8)) + dt.timedelta(minutes=idx * 7)
        duration = int(minutes * 60 * scale)
        cur.execute(
            "INSERT OR IGNORE INTO usage(app_name,duration_seconds,start_time,stream_type,source_timestamp,device_id,metadata_hash,title) VALUES (?,?,?,?,?,?,?,?)",
            (name, duration, start.strftime("%Y-%m-%dT%H:%M:%S"), "app_usage", source, "tart-demo", bundle, f"Demo {name} session"),
        )
        source += 1
    for idx, (domain, url, title, minutes) in enumerate(web):
        start = day.replace(hour=13 + idx) + dt.timedelta(minutes=idx * 11)
        cur.execute(
            "INSERT OR IGNORE INTO usage(app_name,duration_seconds,start_time,stream_type,source_timestamp,device_id,metadata_hash,url,title) VALUES (?,?,?,?,?,?,?,?,?)",
            (domain, minutes * 60, start.strftime("%Y-%m-%dT%H:%M:%S"), "web_usage", source, "tart-demo", domain, url, title),
        )
        source += 1
    for idx, (name, bundle, minutes) in enumerate(media):
        start = day.replace(hour=18 + idx) + dt.timedelta(minutes=idx * 13)
        cur.execute(
            "INSERT OR IGNORE INTO usage(app_name,duration_seconds,start_time,stream_type,source_timestamp,device_id,metadata_hash,title) VALUES (?,?,?,?,?,?,?,?)",
            (name, minutes * 60, start.strftime("%Y-%m-%dT%H:%M:%S"), "media_usage", source, "tart-demo", bundle, f"Demo {name}"),
        )
        source += 1
conn.commit()
rows = cur.execute("SELECT COUNT(*), ROUND(SUM(duration_seconds)/3600.0, 2) FROM usage").fetchone()
print(f"seeded rows={rows[0]} total_hours={rows[1]}")
conn.close()
PY

# Keep the demo settings visible for verification.
echo "Seeded ${BUNDLE_ID} demo activation and usage data"
echo "Database: ${DB_PATH}"
sqlite3 "${DB_PATH}" "SELECT stream_type, COUNT(*), ROUND(SUM(duration_seconds)/3600.0, 2) AS hours FROM usage GROUP BY stream_type ORDER BY stream_type;"
