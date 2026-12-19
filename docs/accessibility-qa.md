# VoiceOver manual QA checklist

Turn VoiceOver on (Cmd+F5) and verify:

- [ ] Overview trend chart: reads a summary (points, average, range, total); hovering/selecting a point adds its date and value.
- [ ] Overview app-share donut: one element reading total and top apps with percentages; the legend rows read individually.
- [ ] Overview weekday/hour heatmap: each cell reads "Mon 9AM", then duration and intensity (or "No activity").
- [ ] Input > Cursor heatmap: a single element reading sample count, clicks and the busiest screen region; no per-bin elements.
- [ ] Menu bar popover: "Today's screen time" with value; each top app reads name then duration; blocks read remaining time; "Open time.md" and "Quit" have hints.
- [ ] App icons are skipped; the app name next to them is read.
- [ ] Projects category donut, Reports charts (app/category/daily/weekday), Web History daily/hourly charts, Herdr daily focus and Input keystroke chart each read one label plus a summary value (totals and peak).

Automated checks: `time.mdRegressionTests/AccessibilityLabelTests.swift`.
