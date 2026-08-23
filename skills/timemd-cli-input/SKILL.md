---
name: timemd-cli-input
description: >-
  Use this skill for time.md CLI questions involving opt-in input tracking:
  typed words, typed keys, typing intensity, keystrokes, mouse events, cursor
  heatmaps, clicks, scrolls, input activity, or privacy-sensitive behavioral
  traces. Trigger whenever the user asks what they typed, typing frequency,
  keyboard/mouse activity, cursor movement, heatmaps, or whether agents can see
  input-tracking data through `timemd`.
compatibility:
  required-tools: [shell]
---

# timemd Input-Tracking CLI Skill

Input-tracking data is more sensitive than ordinary app totals. The CLI only returns rows if the user enabled the underlying time.md input-tracking feature. Keep queries narrow and summaries careful.

## Privacy-first workflow

1. Confirm the prompt actually asks for input/cursor/typing analysis.
2. Prefer aggregates over raw event rows.
3. Use date ranges and limits.
4. Summarize rather than dumping raw words/keys/events.
5. If results are empty, explain likely reasons: input tracking off, content capture off, excluded app, retention pruning, or no events in range.

## Built-in commands

| Question | Command |
| --- | --- |
| Cursor heatmap bins | `timemd cursor-heatmap --since 7d` |
| Top typed words | `timemd top-typed-words --since 7d --limit 50` |
| Top typed keys | `timemd top-typed-keys --since 7d --limit 50` |
| Typing by time bucket | `timemd typing-intensity --since 7d` |
| Input counts by app | `timemd input-event-counts --since 7d --limit 50` |
| Schema for custom input SQL | `timemd schema` |

Use `--app-name`, `--bundle-id`, `--since`, `--until`, or `--limit` when supported by the command catalog/schema.

## Interpreting empty results

Use this explanation pattern:

> I didn't find input-tracking rows for that range. That can mean input tracking is off, the selected tracking level does not store that type of data, the app is excluded, retention pruning removed raw rows, or there simply were no matching events.

Do not instruct users to enable full-content capture unless they explicitly want typed-word analysis and understand the privacy tradeoff.

## Handling typed words

Typed words are sensitive. When reporting them:

- Do not show a long list by default; show top 5–10 or summarize categories.
- Avoid repeating anything that looks like a secret, token, password, recovery code, email body, medical/legal text, or private message.
- If the user asks for full raw output, warn that it may contain sensitive local content and ask for confirmation unless the request is already explicit and narrow.

## Handling cursor heatmaps

Cursor heatmap bins are coordinates, not screenshots. Explain them as spatial intensity samples:

- `screen_id`: display identifier
- `bin_x`, `bin_y`: grid cell coordinates
- `samples`: count/intensity in that cell

For visualization requests, export/query the bins and recommend plotting as a 2D heatmap. Do not imply the CLI captures screen contents.

## Custom SQL examples

Run `timemd schema` first, then adapt column names.

### Input counts by day

```bash
timemd sql '
SELECT date(ts, 'unixepoch', 'localtime') AS day, COUNT(*) AS events
FROM inp.keystroke_events
WHERE ts >= strftime('%s', 'now', '-7 days')
GROUP BY day
ORDER BY day
'
```

### Mouse events by app

```bash
timemd sql '
SELECT bundle_id, kind, COUNT(*) AS events
FROM inp.mouse_events
WHERE ts >= strftime('%s', 'now', '-7 days')
GROUP BY bundle_id, kind
ORDER BY events DESC
LIMIT 50
'
```

## Final answer checklist

- State that input tracking is opt-in/local.
- State the date range and command used.
- Summarize high-level patterns.
- Avoid exposing raw sensitive content unless explicitly requested.
