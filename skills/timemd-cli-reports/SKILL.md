---
name: timemd-cli-reports
description: >-
  Use this skill when a user wants an agent to turn `timemd` CLI results into a
  daily review, weekly report, productivity audit, coaching summary, focus
  analysis, executive summary, Markdown report, or recommendations. Trigger for
  prompts like "summarize my screen time", "what should I improve", "weekly
  review", "analyze my productivity", "make a report", or "tell me where my
  time went".
compatibility:
  required-tools: [shell]
---

# timemd Reporting Skill

This skill converts local `timemd` JSON into a useful narrative. The goal is insight, not a data dump.

## Reporting workflow

1. Pick a time range from the prompt. If missing, default to `7d` for reports and `today` for daily check-ins.
2. Gather a small set of complementary aggregates:
   ```bash
   timemd today --limit 10                 # daily check-in
   timemd top-apps --since 7d --limit 15   # where time went
   timemd daily-trend --since 30d          # trend context
   timemd hourly-distribution --since 7d   # time-of-day pattern
   timemd focus-blocks --since 7d          # longer sessions
   timemd context-switches --since 7d      # fragmentation proxy
   ```
3. Only add raw sessions when the user asks for examples or evidence.
4. Convert seconds into human units.
5. Give practical recommendations tied to observed data.

## Choose the right report shape

### Daily check-in

Use `today`, maybe `sessions --since today --limit 20` if the user wants detail.

```markdown
## Today so far
- Total: ...
- Biggest app/site: ...
- Focus blocks: ...
- Watch-out: ...
```

### Weekly review

Use `top-apps`, `top-categories`, `daily-trend`, `focus-blocks`, and `context-switches`.

```markdown
## Weekly screen-time review
### Executive summary
### Where time went
### Focus and fragmentation
### Notable changes
### Suggestions for next week
### Commands used
```

### Productivity audit

Use app/category totals plus context-switching and hourly distribution. Keep tone non-judgmental; screen time is context-dependent.

### Web/media report

Use `web-usage` or `media-usage` with a clear caveat that these depend on recorded web/media streams.

## Recommendation style

Good recommendations are specific and traceable:

- "Slack is 34% of recorded time after 5pm; consider a 5pm notification cutoff."
- "Most focus blocks start between 9–11am; protect that window."
- "Context switches spike on Tuesday/Thursday; review meeting load or app notification settings."

Avoid moralizing language like "wasted" unless the user uses it first. Prefer "high-attention", "communication-heavy", "fragmented", "deep-work", and "admin".

## Privacy posture

Reports should summarize. Do not paste raw session rows unless requested. If output includes websites, typed words, keys, or cursor data, add a short note that the data is local and potentially sensitive.

## Useful command bundles

### "Where did my week go?"

```bash
timemd top-apps --since 7d --limit 20
timemd top-categories --since 7d --limit 20
timemd daily-trend --since 7d
timemd focus-blocks --since 7d --min-duration-seconds 900
```

### "Am I context switching too much?"

```bash
timemd context-switches --since 14d
timemd app-transitions --since 14d --limit 20
timemd session-buckets --since 14d
```

### "When am I most focused?"

```bash
timemd hourly-distribution --since 30d
timemd typical-day --since 30d
timemd focus-blocks --since 30d --min-duration-seconds 1800
```

## Final answer checklist

- State range analyzed.
- Show 3–6 findings, not every row.
- Include commands used.
- Include caveats about missing/empty data if relevant.
- Offer a follow-up query if the user may want deeper analysis.
