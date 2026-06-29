---
name: timemd-cli-troubleshooting
description: >-
  Use this skill when `timemd` is missing, broken, returning empty data, failing
  to open databases, producing permission errors, not found on PATH, not bundled
  in the app, or when a user asks how to install, repair, uninstall, build, or
  diagnose the time.md CLI. Trigger for CLI setup, PATH, symlink conflicts,
  database path overrides, Full Disk Access/data availability, and source-build
  questions.
compatibility:
  required-tools: [shell]
---

# timemd CLI Troubleshooting

Troubleshoot from least invasive to most invasive. Do not ask the user to change privacy permissions until you have evidence the CLI/app cannot access needed data.

## Quick diagnosis

```bash
command -v timemd
ls -l ~/.local/bin/timemd 2>/dev/null || true
timemd help
timemd list-commands
timemd schema
```

If `timemd` is missing but the app is installed:

```bash
find /Applications -path '*/time.md.app/Contents/Resources/timemd' -type f -perm -111 2>/dev/null | head -5
```

If working from source:

```bash
make install-cli
# or
xcodebuild -project time.md.xcodeproj -scheme timemd -destination 'platform=macOS' build
```

## Install and PATH issues

The app's Settings → CLI Access installs:

```bash
~/.local/bin/timemd -> /path/to/time.md.app/Contents/Resources/timemd
```

If Terminal cannot find it:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
command -v timemd
```

If another file exists at `~/.local/bin/timemd`, tell the user to rename/remove it or use the app's Repair button after resolving the conflict.

## Missing bundled binary

Check inside the app bundle:

```bash
ls -l /Applications/time.md.app/Contents/Resources/timemd
```

If missing, reinstall or rebuild time.md. A source build should embed the `timemd` tool in `time.md.app/Contents/Resources/timemd`.

## Empty or incomplete data

Run progressively:

```bash
timemd today --limit 5
timemd top-apps --since 30d --limit 10
timemd top-apps --since all --limit 10
timemd schema
```

Possible causes:

- time.md has not recorded sessions yet.
- The requested date range is too narrow.
- Browser/media/input features are disabled or permission-gated.
- The CLI is pointed at the wrong data directory.
- Input-tracking raw rows were pruned by retention settings.

## Database path overrides

For diagnostics or test fixtures:

```bash
TIMEMD_DATA_DIR=/path/to/time-md-data timemd schema
SCREENTIME_DB_PATH=/path/to/screentime.db timemd today
```

If overrides fix the issue, the default data directory may be missing or the app may be using a different support location.

## Permission boundaries

The CLI reads databases that time.md writes. It does not itself grant macOS permissions.

- App/session totals usually depend on time.md's local database.
- Browser history may require Full Disk Access for the app to collect browser data.
- Input tracking requires the user to enable the feature and grant relevant macOS permissions.

Explain permission requests in plain language and only for the feature the user asked about.

## Useful error handling

| Symptom | Likely action |
| --- | --- |
| `timemd: command not found` | Install from Settings → CLI Access; fix PATH. |
| Conflict in app UI | Remove/rename existing `~/.local/bin/timemd`. |
| Bundled binary missing | Reinstall app or rebuild `time.md` scheme. |
| Database open failure | Check `~/Library/Application Support/time.md`; try `TIMEMD_DATA_DIR`. |
| Empty web/media/input output | Check feature-specific settings and permissions; widen range. |
| SQL column error | Run `timemd schema` and adjust query. |

## Final answer style

Give a short diagnostic result, then exact next command(s). Avoid long theory until the basic checks have run.
