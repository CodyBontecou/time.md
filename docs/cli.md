# timemd CLI

`timemd` is the first-class automation interface for time.md. It reads the local time.md databases and prints JSON so Terminal commands, scripts, and coding agents can inspect screen-time data without exporting files first.

## Install

From the app, open **Settings → CLI Access → Install**. This creates:

```bash
~/.local/bin/timemd -> /Applications/time.md.app/Contents/Resources/timemd
```

If your shell cannot find it, add `~/.local/bin` to your PATH:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

From source:

```bash
make install-cli
```

## Usage

```bash
timemd help
timemd list-commands
timemd today --limit 5
timemd top-apps --since 7d --limit 20
timemd sessions --since today --app-name Slack --limit 50
timemd sql 'SELECT app_name, SUM(duration_seconds) AS seconds FROM usage GROUP BY app_name ORDER BY seconds DESC LIMIT 10'
```

All command output is JSON. Use `jq` for formatting or downstream automation:

```bash
timemd top-apps --since 7d --limit 10 | jq '.rows[] | {app_name, total_seconds}'
```

## Arguments

CLI flags map directly to command arguments. Hyphens become underscores.

```bash
timemd top-apps --stream-type app_usage --limit 20
timemd call get_top_apps --stream_type app_usage --limit=20
timemd top-apps --json '{"since":"30d","limit":10}'
```

Common date ranges: `today`, `yesterday`, `7d`, `30d`, `this_week`, `this_month`, `this_year`, `all`, or an ISO date such as `2026-06-28`.

## Command naming

Most commands have a canonical `get_*` name and a shorter alias:

```bash
timemd get_today
timemd today

timemd get_top_apps --since 7d
timemd top-apps --since 7d
```

Use `timemd call <canonical-name>` when you want to avoid alias resolution.

## Data location

By default, `timemd` reads:

- `~/Library/Application Support/time.md/screentime.db`
- `~/Library/Application Support/time.md/category-mappings.db`
- `~/Library/Application Support/time.md/input-tracking.db`

Override paths for development or diagnostics:

```bash
TIMEMD_DATA_DIR=/path/to/time-md-data timemd today
SCREENTIME_DB_PATH=/path/to/screentime.db timemd schema
```

## SQL mode

`timemd sql` accepts read-only SQL only. The CLI permits a single `SELECT`, `WITH`, or `EXPLAIN` statement.

```bash
timemd schema

timemd sql '
  SELECT app_name, SUM(duration_seconds) AS seconds
  FROM usage
  WHERE start_time >= date("now", "-7 days")
  GROUP BY app_name
  ORDER BY seconds DESC
  LIMIT 10
'
```

Attached databases are available as:

- `cat.app_category_map`
- `inp.keystroke_events`
- `inp.mouse_events`
- `inp.typed_words`
- `inp.cursor_heatmap_bins`

## Coding-agent usage

Agent-facing skills live in [`skills/`](../skills/) and ship inside the Mac app at `time.md.app/Contents/Resources/skills`. In Settings → CLI Access, use **Copy Path**, **Reveal**, or **Copy Prompt** under Agent Skills to hand those files to an agent or install them into an agent-specific skills directory.

- `timemd-cli` — default CLI workflow
- `timemd-cli-sql` — custom read-only SQL
- `timemd-cli-reports` — daily/weekly/productivity reports
- `timemd-cli-input` — opt-in input-tracking analysis
- `timemd-cli-troubleshooting` — install/PATH/data diagnostics

Ask an agent to use the CLI directly, for example:

> Run `timemd schema`, then use `timemd sql` to find my top apps this week. Return a short summary and include the exact SQL you used.

Recommended pattern:

1. Run `timemd schema` or `timemd list-commands` first.
2. Prefer built-in commands such as `today`, `top-apps`, and `sessions`.
3. Use `timemd sql` only for custom questions not covered by a built-in command.
4. Treat the JSON output as local/private user data.

## Core commands

Run `timemd list-commands` for the authoritative catalog. Common commands include:

| Command | Purpose |
| --- | --- |
| `schema` | Describe available tables, columns, stream types, and metadata. |
| `today` | Today's total screen time, top apps, and stream breakdown. |
| `range-totals` | Totals grouped by stream type for a date range. |
| `top-apps` | Top apps by total duration. |
| `top-categories` | Top user-defined categories by duration. |
| `sessions` | Raw session rows, optionally filtered by app or stream type. |
| `hourly-distribution` | Screen time grouped by hour of day. |
| `daily-trend` | Per-day totals across a date range. |
| `app-detail` | Deep dive for one app. |
| `web-usage` | Browser activity aggregated by app/domain. |
| `media-usage` | Media-consumption activity. |
| `longest-sessions` | Longest individual sessions. |
| `focus-blocks` | Sessions above a duration threshold. |
| `context-switches` | Daily app session counts. |
| `app-transitions` | Most common app-to-app transitions. |
| `compare-periods` | Compare totals and per-app deltas for two ranges. |
| `heatmap` | Weekday × hour screen-time heatmap. |
| `cursor-heatmap` | Cursor heatmap bins from opt-in input tracking. |
| `top-typed-words` | Frequently typed words when content capture is enabled. |
| `top-typed-keys` | Most pressed keys by virtual key code. |
| `typing-intensity` | Keystrokes per time bucket. |
| `input-event-counts` | Keystroke and mouse-event counts by app. |
| `sql` | Run one read-only SQL query. |
