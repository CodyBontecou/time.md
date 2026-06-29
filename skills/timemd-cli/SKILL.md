---
name: timemd-cli
description: >-
  Use this skill whenever a user asks an agent to inspect, query, summarize, or
  reason about local time.md screen-time data through the `timemd` command-line
  tool. Trigger for prompts about "time.md", "timemd", "screen time", "top
  apps", "sessions", "productivity", "web usage", "media usage", "focus
  blocks", "context switches", or "run the CLI". This is the default skill for
  agent-first time.md CLI usage; prefer it before inventing shell or SQL
  workflows from scratch.
compatibility:
  required-tools: [shell]
---

# timemd CLI Agent Workflow

`timemd` is the first-class automation interface for time.md. It reads the user's local time.md SQLite databases and prints JSON. Treat all command output as local/private user data.

## Start here

1. Check that the CLI exists:
   ```bash
   command -v timemd || find /Applications "$PWD" -path '*/Contents/Resources/timemd' -type f 2>/dev/null | head -5
   ```
2. If `timemd` is available, run the smallest command that answers the question.
3. If the question is broad or custom, run `timemd schema` before writing SQL.
4. Parse JSON and summarize findings. Include the exact command(s) used when helpful.
5. Do not imply data was uploaded. The CLI reads local files and prints local JSON.

## Command selection

| User wants | Prefer |
| --- | --- |
| "today", "how am I doing today" | `timemd today --limit 10` |
| top apps/sites over a period | `timemd top-apps --since 7d --limit 20` |
| per-category totals | `timemd top-categories --since 30d --limit 20` |
| individual sessions | `timemd sessions --since today --limit 50` |
| app deep dive | `timemd app-detail --app-name "Slack" --since 30d` |
| daily trend | `timemd daily-trend --since 30d` |
| hourly pattern | `timemd hourly-distribution --since 30d` |
| weekday/weekend pattern | `timemd weekday-breakdown --since 30d` or `timemd weekend-vs-weekday --since 30d` |
| focus blocks | `timemd focus-blocks --since 7d --min-duration-seconds 900` |
| context switching | `timemd context-switches --since 14d` |
| web usage | `timemd web-usage --since 7d --limit 25` |
| media usage | `timemd media-usage --since 30d --limit 25` |
| compare periods | `timemd compare-periods --current-since 7d --previous-since 14d --previous-until 7d` |
| custom query | Use `timemd schema`, then `timemd sql 'SELECT ...'` |
| command catalog | `timemd list-commands` |

Common date ranges: `today`, `yesterday`, `7d`, `30d`, `this_week`, `this_month`, `this_year`, `all`, or `yyyy-MM-dd`.

## Argument rules

Flags map to JSON arguments. Hyphens become underscores.

```bash
timemd top-apps --since 7d --stream-type app_usage --limit=20
timemd top-apps --json '{"since":"30d","limit":10}'
timemd call get_top_apps --since 7d
```

Use quotes around app names and SQL strings.

## Output handling

- Expect JSON on stdout and errors on stderr.
- Prefer machine parsing over text scraping: `jq`, Python JSON, or the agent's JSON parser.
- For long arrays, cap with CLI `--limit` rather than piping huge output to the model.
- If JSON includes seconds, translate to minutes/hours in the final answer.
- Include uncertainty when the data may be incomplete, e.g. "based on recorded sessions".

## Privacy and consent

The CLI can expose sensitive behavioral data. Minimize what you query:

- Use aggregates before raw sessions.
- Do not query typed words, keys, or input events unless the user asks about input tracking or typing/cursor behavior.
- Do not save raw outputs to files unless the user requested an export or audit artifact.
- If sharing results, summarize rather than dumping raw session rows.

## Good final answer shape

For analysis tasks, use:

```markdown
Summary: [one sentence]

Key findings:
- [finding with hours/minutes]
- [finding with trend/comparison]

Commands used:
- `timemd ...`

Notes:
- [data boundary, if relevant]
```

For command-help tasks, provide exact copy-paste commands and one short explanation per command.
