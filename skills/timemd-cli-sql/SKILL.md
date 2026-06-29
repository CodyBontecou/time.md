---
name: timemd-cli-sql
description: >-
  Use this skill when a user needs custom time.md analysis that is not directly
  answered by a built-in `timemd` command, asks for SQL, asks about the schema,
  wants joins across usage/categories/input tables, or asks an agent to "figure
  it out from the database". Trigger for `timemd sql`, raw queries, schema
  inspection, SQLite questions, custom date filters, top-N reports with special
  conditions, and agent-written time.md analytics queries.
compatibility:
  required-tools: [shell]
---

# timemd SQL Query Skill

Use `timemd sql` for custom analysis only after checking whether a built-in command answers the question. SQL mode is read-only and should stay that way.

## Workflow

1. Run schema first for non-trivial questions:
   ```bash
   timemd schema
   ```
2. Draft one single read-only query: `SELECT`, `WITH`, or `EXPLAIN`.
3. Add a `LIMIT` for row-level outputs.
4. Run through the CLI:
   ```bash
   timemd sql 'SELECT ...'
   ```
5. Summarize results and include the exact SQL when the user may want to audit it.

## Safety rules

- Do not use `INSERT`, `UPDATE`, `DELETE`, `DROP`, `ALTER`, `CREATE`, `PRAGMA writable_schema`, `ATTACH`, or multiple statements.
- Prefer aggregate output over raw rows.
- Use `LIMIT` for sessions/events.
- Treat query results as local/private data.
- Never ask the user to grant more permissions unless a command/error proves the data source is unavailable.

## Known databases and aliases

Default data directory: `~/Library/Application Support/time.md/`.

- Main usage DB: `screentime.db`, table commonly named `usage`.
- Category DB is attached as `cat`, with `cat.app_category_map`.
- Input DB is attached as `inp`, with `inp.keystroke_events`, `inp.mouse_events`, `inp.typed_words`, `inp.cursor_heatmap_bins` when present.

Always trust `timemd schema` over memory if column names differ.

## Date filtering pattern

Use the schema's timestamp/date columns. Typical patterns:

```sql
WHERE start_time >= date('now', '-7 days')
```

or, if timestamps are numeric epoch seconds:

```sql
WHERE start_timestamp >= strftime('%s', 'now', '-7 days')
```

Confirm from `timemd schema` before using numeric timestamp columns.

## Query templates

### Top apps with category

```bash
timemd sql '
SELECT
  u.app_name,
  COALESCE(c.category, "Uncategorized") AS category,
  SUM(u.duration_seconds) AS seconds,
  COUNT(*) AS sessions
FROM usage u
LEFT JOIN cat.app_category_map c ON lower(c.app_name) = lower(u.app_name)
WHERE u.start_time >= date("now", "-30 days")
GROUP BY u.app_name, category
ORDER BY seconds DESC
LIMIT 25
'
```

### Daily totals

```bash
timemd sql '
SELECT date(start_time) AS day, SUM(duration_seconds) AS seconds
FROM usage
WHERE start_time >= date("now", "-30 days")
GROUP BY day
ORDER BY day
'
```

### Long raw sessions, capped

```bash
timemd sql '
SELECT app_name, start_time, duration_seconds, stream_type
FROM usage
WHERE start_time >= date("now", "-7 days")
ORDER BY duration_seconds DESC
LIMIT 50
'
```

### Web usage by domain/app

```bash
timemd sql '
SELECT app_name, metadata_title, SUM(duration_seconds) AS seconds, COUNT(*) AS sessions
FROM usage
WHERE stream_type = "web_usage" AND start_time >= date("now", "-7 days")
GROUP BY app_name, metadata_title
ORDER BY seconds DESC
LIMIT 25
'
```

## Troubleshooting SQL

- If a column is missing, rerun `timemd schema` and adapt.
- If results are empty, try a wider range: `30d` or `all` with built-in commands first.
- If the database cannot open, switch to the troubleshooting skill or ask the user to install/open time.md.

## Final answer format

```markdown
I queried [range/filter].

Findings:
- ...

SQL used:
```sql
...
```

Caveat: [if data is empty/incomplete/sensitive]
```
