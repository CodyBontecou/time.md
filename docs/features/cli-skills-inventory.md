# timemd CLI — Exhaustive Inventory

Scope: read-only exploration of `timemd/*.swift` (Database.swift, Handlers.swift, main.swift, Range.swift, Tools.swift), all `skills/timemd-cli*/SKILL.md`, and `docs/cli.md`. No code was modified.

Sources:
- `timemd/main.swift` — entry point, CLI mode dispatch, argument parser, help text
- `timemd/Tools.swift` — declarative catalog of 40 commands (names, descriptions, JSON schemas)
- `timedm/Handlers.swift` — command implementations (`Handlers.dispatch`)
- `timemd/Database.swift` — SQLite access, ATTACH, read-only guard, env overrides
- `timemd/Range.swift` — date-range specifier parsing
- `docs/cli.md` — install, usage, argument rules, SQL mode, agent skills
- `skills/timemd-cli{,-input,-reports,-sql,-troubleshooting}/SKILL.md`
- `Makefile` (install-cli / uninstall-cli targets, referenced by docs & skills)

---

## 1. Install mechanism

Two paths (both documented in `docs/cli.md` and `skills/timemd-cli-troubleshooting/SKILL.md`):

1. **From the app**: Settings → CLI Access → Install creates a symlink:
   ```
   ~/.local/bin/timemd -> /Applications/time.md.app/Contents/Resources/timemd
   ```
   If PATH misses it: `export PATH="$HOME/.local/bin:$PATH"` in `~/.zshrc`.
   Settings also offers **Copy Path**, **Reveal**, **Copy Prompt** for agent skills (skills ship inside the app at `time.md.app/Contents/Resources/skills`).
2. **From source** (`Makefile`):
   ```
   make install-cli     # xcodebuild -scheme timemd build + ln -sf into $(CLI_BIN_DIR)=~/.local/bin
   make uninstall-cli   # rm -f ~/.local/bin/timemd
   ```
   Troubleshooting skill also cites direct `xcodebuild -project time.md.xcodeproj -scheme timemd -destination 'platform=macOS' build`.

## 2. Data locations & environment

Default directory resolution (`Database.appDataDir`), in order:
1. `TIMEMD_DATA_DIR` env var (tilde-expanded) if set.
2. `SCREENTIME_DB_PATH` env var — its parent directory becomes the data dir; the exact path is used for screentime.db.
3. First existing candidate containing `screentime.db`: POSIX real home `~/Library/Application Support/time.md` (via `getpwuid`, not `NSHomeDirectory`), then current working directory, then `/data`.
4. Falls back to `~/Library/Application Support/time.md`.

Files used:
| File | Role |
| --- | --- |
| `screentime.db` | Main DB, opened `SQLITE_OPEN_READONLY \| SQLITE_OPEN_FULLMUTEX`, busy timeout 5000 ms |
| `category-mappings.db` | Attached as `cat` (if file exists) → `cat.app_category_map` |
| `input-tracking.db` | Attached as `inp` (if file exists) → `inp.keystroke_events`, `inp.mouse_events`, `inp.typed_words`, `inp.cursor_heatmap_bins` |
| `current_session.json` | Hint file written by ActiveAppTracker; powers live-session injection (`app_name`, `start_timestamp`, optional `stream_type`) |

## 3. Top-level CLI modes (`main.swift:handleCLIMode`)

| Invocation | Behavior | Exit code |
| --- | --- | --- |
| `timemd` / `timemd help` / `--help` / `-h` | Prints plain-text help to stdout | 0 |
| `timemd list-commands` (alias `commands`) | Pretty-printed JSON array of `{name, description}` for all 40 catalog entries | 0 |
| `timemd call <command> [opts]` | Runs an **exact** canonical command name (no alias/prefix resolution). Usage error if name unresolvable | 0 / 1 on error |
| `timemd sql '<select…>'` (alias `query`) | If first remaining token doesn't start with `--`, joins all tokens as the `sql` argument → runs `raw_query`; otherwise parses flags (`--json '{"sql":…}'` etc.) | 0 / 1 |
| `timemd <command-or-alias> [opts]` | Alias-resolved dispatch (see §4) | 0 / 1 |

Error handling: exceptions print `Error: <message>` + `Run \`timemd help\` for usage.` to **stderr**, exit 1. Success writes handler JSON to stdout (newline-appended if missing), exit 0.

### Argument parsing rules (`parseCLIArguments`)
- `--key value` and `--key=value`; hyphens in keys converted to underscores.
- Boolean flags: `--flag` alone (or followed by another `--token`) → `true`.
- Value coercion: `"true"/"false"` → bool, integer → Int64, decimal → Double, else string.
- `--json '<object>'` or `--args '<object>'`: merges a literal JSON object into the arguments (later keys win).
- Positional arguments other than the command name are errors ("Unexpected positional argument").
- `resolveCommandName`: trims, converts `-`→`_`; accepts exact canonical name; else tries prefixing `get_`; `raw`/`raw_query` map to `raw_query`.

## 4. Command naming / aliases

Canonical names are `get_*` except `compare_periods` and `raw_query`. Docs style uses short kebab-case aliases resolved at runtime:

| Canonical | Aliases that resolve |
| --- | --- |
| `get_today` | `today`, `get-today` |
| `get_top_apps` | `top-apps`, `get-top-apps`, `get_top_apps` |
| `compare_periods` | `compare-periods`, `compare_periods` |
| `raw_query` | `raw`, `raw_query` (also reached via `timemd sql`) |
| … | every other `get_x` reachable as `x` or `get-x` |

Use `timemd call <canonical>` to bypass alias resolution.

## 5. Date-range specifiers (`Range.swift`)

Accepted for `since`/`until` (and current_/previous_ variants):
- Keywords: `today`, `yesterday`, `this_week`, `this_month`, `this_year`, `all` (epoch 0)
- Relative: `<n>d`, `<n>w`, `<n>m`, `<n>y` (e.g. `7d`, `2w`) — subtracted from now
- ISO dates: `yyyy-MM-dd`, `yyyy-MM-ddTHH:mm`, `yyyy-MM-ddTHH:mm:ss`
- Unknown strings silently fall back to **7 days ago**.
- Output ranges are half-open `[start, end)` local ISO `yyyy-MM-dd'T'HH:mm:ss`; `until` defaults to start of tomorrow.

## 6. JSON output contract

- **All successful output is JSON on stdout**, pretty-printed (`JSONSerialization` with `.prettyPrinted`, `.sortedKeys`, `.fragmentsAllowed`), newline-terminated.
- Errors go to stderr as human-readable text; stdout stays empty; exit 1.
- Nearly every range-based command returns a top-level `"range": {"start": …, "end": …}` plus result arrays/objects (`rows`, `apps`, `sessions`, `days`, `buckets`, `cells`, `bins`, `words`, `keys`, `points`, `transitions`, `streaks`, etc.).
- Seconds are numbers (Double); counts are integers; NULLs serialize as `null`.
- `raw_query` returns `{"row_count": N, "rows": [...]}`.
- No pagination beyond per-command `limit` caps; no streaming/chunked output — each invocation prints one complete JSON document at exit ("call mode" = one-shot process per query).

## 7. SQL passthrough (`raw_query`)

Implementation `Database.queryReadOnlyRaw`:
- Trims whitespace and leading/trailing semicolons, uppercases for the prefix check.
- Permits only statements starting with `SELECT`, `WITH`, or `EXPLAIN`.
- Rejects **any** interior `;` (blocks multi-statement injection; note this also rejects semicolons inside string literals).
- Error type: `Only SELECT/WITH/EXPLAIN queries are allowed: <sql>` (exit 1).
- Runs against the read-only connection with `cat` and `inp` attached, so cross-database joins work (`cat.app_category_map`, `inp.*` tables).
- Documented attached-table shortcuts: `cat.app_category_map`, `inp.keystroke_events`, `inp.mouse_events`, `inp.typed_words`, `inp.cursor_heatmap_bins`.

## 8. Cross-cutting behaviors (Handlers.swift)

- **Dedup clause**: every usage query excludes knowledgeC rows when an identical `(app_name, start_time)` `direct_observation` row exists within the same range (prefers the in-app tracker; preserves knowledgeC-only sessions).
- **Live-session injection**: when the queried range includes "now" (`rangeEnd > now ≥ rangeStart`), the current session from `current_session.json` is merged into results of `get_range_totals`, `get_today`, `get_top_apps` (app_usage only), incrementing totals/counts and re-sorting.
- **App-name fuzzy resolution** (`sessions`, `hourly_distribution`, `daily_trend`, `heatmap`, `app_detail`, `typical_day`): exact match → collapse dots/spaces + case-insensitive LIKE ordered by total usage → fall back to original string (graceful zero rows). Accepts bundle IDs or names like `"World of Warcraft"`.
- **Graceful degradation**: category commands return empty arrays + `"note": "No category mappings database found."` when `cat` is absent.

---

## 9. Complete command catalog (40 commands, from `Tools.all()` / `Handlers.dispatch`)

Legend: ★ = required argument. Defaults shown where implemented. Limits are clamped (`max(1, min(x, cap))`).

### Schema & meta
| # | Command | Args | Returns / behavior |
|---|---|---|---|
| 1 | `get_schema` (alias `schema`) | none | Full schema doc: DB paths, attachment flags (`category_db_attached`, `input_tracking_db_attached`), tables `usage`, `cat.app_category_map`, `inp.keystroke_events`, `inp.mouse_events`, `inp.typed_words`, `inp.cursor_heatmap_bins` with column types/descriptions, stream_types list, metadata_hash values. Recommended first call. |
| 2 | `list-commands` / `commands` (CLI-level, not in catalog) | none | JSON `[{name, description}]` of all 40 commands. Authoritative catalog per docs. |

### Totals & overview
| # | Command | Args | Returns |
|---|---|---|---|
| 3 | `get_range_totals` (`range-totals`) | `since` (def 7d), `until` | `total_seconds` grand total + `by_stream` rows (`stream_type`, `total_seconds`, `session_count`) for app_usage/web_usage/media_usage. Live session injected. |
| 4 | `get_today` (`today`) | `limit` (def 20, max 500) | Today's `date`, `total_seconds`, `by_stream`, `top_apps`. Live session injected into both breakdowns. |
| 5 | `get_top_apps` (`top-apps`) | `since` (def 7d), `until`, `limit` (def 25, max 500), `stream_type` | `apps` rows: `app_name`, `total_seconds`, `session_count`. Optional stream filter; live app_usage session injected unless filtered to non-app stream. |
| 6 | `get_top_categories` (`top-categories`) | `since` (def 7d), `until`, `limit` (def 20, max 500) | Categories via LEFT JOIN `cat.app_category_map`, uncategorized bucketed as `Uncategorized`; rows include `app_count`. Graceful empty+note without cat DB. |
| 7 | `compare_periods` (`compare-periods`) | `current_since` (def 7d), `current_until`, `previous_since` (def 14d), `previous_until` (defaults to `current_since`), `limit` (def 25, max 500) | `current_total`, `previous_total`, `app_deltas` sorted by |delta| desc: `current_seconds`, `previous_seconds`, `delta_seconds`, `percent_change` (null if previous=0; −100 for apps only in previous). |

### Sessions & detail
| # | Command | Args | Returns |
|---|---|---|---|
| 8 | `get_sessions` (`sessions`) | `since` (def **1d**), `until`, `app_name` (fuzzy), `stream_type`, `limit` (def 500, max 10000) | Raw non-aggregated rows: `app_name`, `duration_seconds`, `start_time`, `stream_type`, `device_id`, `metadata_hash`; ordered start_time DESC; top-level `count`. |
| 9 | `get_app_detail` (`app-detail`) | ★`app_name`, `since` (def 30d), `until` | `summary` (total/session_count/first_seen/last_seen/longest_session), `daily_trend`, `hourly_distribution`, `longest_sessions` (top 10), resolved `category` (Uncategorized default). |
| 10 | `get_longest_sessions` (`longest-sessions`) | `since` (def 30d), `until`, `limit` (def 20, max 500), `stream_type` | Individual sessions ordered duration DESC. |
| 11 | `get_session_buckets` (`session-buckets`) | `since` (def 7d), `until` | Counts/seconds per duration bucket `<1m, 1-5m, 5-15m, 15-30m, 30-60m, 60m+` (fixed sort order). |
| 12 | `get_focus_blocks` (`focus-blocks`) | `since` (def 7d), `until`, `min_duration_seconds` (number, def 900) | `by_day` aggregates + individual qualifying blocks. |
| 13 | `get_context_switches` (`context-switches`) | `since` (def 7d), `until` | Daily count of app_usage sessions as fragmentation proxy; explanatory `note`. |
| 14 | `get_app_transitions` (`app-transitions`) | `since` (def 7d), `until`, `limit` (def 25, max 500) | `from_app → to_app` pairs via LAG window function partitioned by day; `transition_count`. |

### Trends & patterns
| # | Command | Args | Returns |
|---|---|---|---|
| 15 | `get_hourly_distribution` (`hourly-distribution`) | `since` (def 7d), `until`, `app_name` | Seconds/sessions per hour 0–23. |
| 16 | `get_daily_trend` (`daily-trend`) | `since` (def 30d), `until`, `app_name` | One row per calendar day. |
| 17 | `get_weekday_breakdown` (`weekday-breakdown`) | `since` (def 30d), `until` | Per weekday 0=Sun..6=Sat totals + computed `average_seconds` over `days_observed`. |
| 18 | `get_heatmap` (`heatmap`) | `since` (def 30d), `until`, `app_name`, `stream_type` | Weekday × hour `cells`. |
| 19 | `get_typical_day` (`typical-day`) | `since` (def 30d), `until`, `app_name` | Mean seconds per hour across observed days (`average_seconds` = total / distinct-day count); echoes `days_observed`. |
| 20 | `get_time_of_day_split` (`time-of-day-split`) | `since` (def 7d), `until` | Periods night(<6)/morning(6–11)/afternoon(12–16)/evening(17–20)/late_night(21–23) with documented boundaries in `period_ranges`. |
| 21 | `get_weekend_vs_weekday` (`weekend-vs-weekday`) | `since` (def 30d), `until` | weekend vs weekday totals + `average_seconds_per_day`. |
| 22 | `get_daily_app_breakdown` (`daily-app-breakdown`) | `since` (def 7d), `until`, `top_per_day` (def 5, max 50) | Per day, top-N apps ranked (ROW_NUMBER window). |
| 23 | `get_first_last_use` (`first-last-use`) | `since` (def 30d), `until`, `stream_type` (def app_usage) | Daily `first_session` / `last_session` starts + totals. |
| 24 | `get_active_days` (`active-days`) | `since` (def 30d), `until` | Active days (total_seconds > 0) plus computed `zero_days` gaps and `zero_day_count`. |

### Web / media / categories / devices
| # | Command | Args | Returns |
|---|---|---|---|
| 25 | `get_web_usage` (`web-usage`) | `since` (def 7d), `until`, `limit` (def 50, max 500) | Aggregates where stream_type='web_usage' by app/domain. |
| 26 | `get_media_usage` (`media-usage`) | `since` (def 7d), `until`, `limit` (def 50, max 500) | Same for media_usage. |
| 27 | `get_category_trend` (`category-trend`) | `since` (def 30d), `until` | Per-day per-category totals; graceful empty+note without cat DB. |
| 28 | `get_devices` (`devices`) | none | Distinct `device_id` with session counts, total seconds, first/last seen (NULL device_ids excluded). |
| 29 | `get_stream_types` (`stream-types`) | none | Distinct stream_types overall with counts/seconds/first-last seen. |
| 30 | `get_category_mappings` (`category-mappings`) | none | All app→category rows sorted by app_name; graceful empty+note. |

### Discovery & behavioral analytics
| # | Command | Args | Returns |
|---|---|---|---|
| 31 | `get_new_apps` (`new-apps`) | `since` (def 30d), `until`, `limit` (def 25, max 500) | Apps whose global first-ever session falls inside the range; period totals/count. |
| 32 | `get_abandoned_apps` (`abandoned-apps`) | `current_since` (def 7d), `current_until`, `previous_since` (def 14d), `previous_until` (defaults to current_since), `limit` (def 25, max 500) | Apps present previously but absent currently; `abandoned_count`. |
| 33 | `get_usage_streaks` (`usage-streaks`) | `since` (def **all**), `until`, `limit` (def 10, max 100) | Consecutive-day streaks via gaps-and-islands (`start_day`, `end_day`, `length`). |
| 34 | `get_pickup_count` (`pickup-count`) | `since` (def 7d), `until`, `threshold_seconds` (def 10) | Count/avg/total of app_usage sessions shorter than threshold (phone-pickup proxy) + daily breakdown. |
| 35 | `get_metadata_hash_breakdown` (`metadata-hash-breakdown`) | `since` (def all), `until` | Distinct metadata_hash sources (direct_observation vs knowledgeC) with counts/totals; nulls labeled `(null)`. Note: this handler skips the dedup clause deliberately. |

### Input tracking (opt-in; requires `inp` attach)
| # | Command | Args | Returns |
|---|---|---|---|
| 36 | `get_cursor_heatmap` (`cursor-heatmap`) | `since` (def 7d), `until`, `screen_id` (int), `bundle_id` | 32-px grid bins grouped by screen/bin: `samples` summed; `bin_size_pixels: 32`. Empty if tracking off. |
| 37 | `get_top_typed_words` (`top-typed-words`) | `since` (def 7d), `until`, `bundle_id`, `limit` (def 50, max 500) | Word totals from `inp.typed_words`; requires "Record actual letters typed"; password-shaped tokens pre-filtered upstream. |
| 38 | `get_top_typed_keys` (`top-typed-keys`) | `since` (def 7d), `until`, `limit` (def 50, max 500) | Key-code counts from `inp.keystroke_events` regardless of content capture (catalog description mentions human-readable label; implementation emits raw `key_code` + `count`). |
| 39 | `get_typing_intensity` (`typing-intensity`) | `since` (def **1d**), `until`, `granularity` ('minute'/'hour', def hour) | Keystrokes per time bucket (`bucket`, `count`). |
| 40 | `get_input_event_counts` (`input-event-counts`) | `since` (def 7d), `until`, `limit` (def 25, max 500) | `by_bundle.keystrokes` and `by_bundle.mouse_events` lists; NULL bundles labeled `(unknown)`. |

### SQL passthrough
| # | Command | Args | Returns |
|---|---|---|---|
| — | `raw_query` (aliases `raw`; invoked via `timemd sql`/`query`) | ★`sql` | `{"row_count": N, "rows": [...]}`; read-only SELECT/WITH/EXPLAIN, single statement, `cat`/`inp` attached. |

---

## 10. Skills inventory (agent-facing capabilities)

All five skills declare `compatibility.required-tools: [shell]` and ship in-app at `Contents/Resources/skills`.

### `skills/timemd-cli/SKILL.md` — default workflow
- Trigger terms: time.md, timemd, screen time, top apps, sessions, productivity, web/media usage, focus blocks, context switches.
- Start-here ritual: verify CLI exists (`command -v timemd || find /Applications "$PWD" -path '*/Contents/Resources/timemd' …`), run smallest sufficient command, run `schema` before custom SQL, parse JSON, summarize with commands cited; never imply upload.
- Command-selection table mapping user intents → exact commands (today, top-apps, top-categories, sessions, app-detail, daily-trend, hourly-distribution, weekday/weekend breakdown, focus-blocks, context-switches, web/media usage, compare-periods, sql fallback, list-commands).
- Argument rules (flags↔JSON args, hyphen→underscore, `--json '{…}'`, `call` for canonical names), output handling (JSON on stdout, errors stderr, prefer jq/machine parsing, cap with --limit, convert seconds to human units, state uncertainty).
- Privacy posture: aggregates before raw rows; don't touch typed words/keys/input events unless explicitly asked; don't save raw outputs unprompted; summarize rather than dump.
- Prescribed final-answer shape (Summary / Key findings / Commands used / Notes).

### `skills/timemd-cli-sql/SKILL.md` — custom SQL
- Workflow: schema first → one read-only SELECT/WITH/EXPLAIN → add LIMIT → run → report SQL used.
- Safety rules: forbid INSERT/UPDATE/DELETE/DROP/ALTER/CREATE/writable_schema PRAGMA/ATTACH/multi-statement; prefer aggregates; treat results as private; don't request extra permissions without proof.
- Known attachments (`cat`, `inp`) and databases; trust `timemd schema` over memory.
- Date-filter patterns (`date('now','-7 days')` vs epoch `strftime('%s',…)`) and four ready-made templates: top apps w/ category join, daily totals, longest sessions capped, web usage by domain/app (uses `metadata_title` column — see §12 discrepancies).
- Troubleshooting pointers + mandated answer format including verbatim SQL and caveats.

### `skills/timemd-cli-reports/SKILL.md` — narrative reports
- Report workflow: pick range (default 7d reports / today check-in), gather complementary aggregates (today/top-apps/daily-trend/hourly-distribution/focus-blocks/context-switches), raw sessions only as evidence, human units, traceable recommendations.
- Report shapes: Daily check-in, Weekly review (executive summary → where time went → focus/fragmentation → notable changes → suggestions → commands used), Productivity audit (non-judgmental tone), Web/media report (with caveat).
- Recommendation style: specific percentages/time windows; banned moralizing vocabulary ("wasted"); preferred vocabulary ("high-attention", "communication-heavy", "fragmented", "deep-work", "admin").
- Three command bundles: "Where did my week go?", "Am I context switching too much?" (context-switches + app-transitions + session-buckets), "When am I most focused?" (hourly-distribution + typical-day + focus-blocks @1800s).
- Final-answer checklist: state range, 3–6 findings, commands used, data caveats, offer follow-up.

### `skills/timemd-cli-input/SKILL.md` — opt-in input tracking
- Privacy-first workflow: confirm intent, aggregates first, narrow ranges/limits, summarize; explain empty results (tracking off, level mismatch, excluded app, retention pruning, no events).
- Built-in command table: cursor-heatmap, top-typed-words, top-typed-keys, typing-intensity, input-event-counts, schema.
- Typed-word handling: show top 5–10 or summarize; never echo secret/password-shaped/private content; warn + confirm before full dumps.
- Cursor heatmap semantics: bins are coordinates/intensity, not screenshots (screen_id / bin_x / bin_y / samples).
- Custom-SQL examples (note: they reference `event_time`/`event_type` columns — see §12 discrepancies).
- Final-answer checklist emphasizing local/opt-in nature.

### `skills/timemd-cli-troubleshooting/SKILL.md` — install/data diagnostics
- Least-invasive diagnosis ladder: `command -v timemd` → symlink check → help/list-commands/schema; locate bundled binary under /Applications; source-build instructions (`make install-cli`, xcodebuild).
- PATH fix recipe; conflict resolution (rename/remove stray `~/.local/bin/timemd`, or app Repair button).
- Empty-data escalation path (today → top-apps 30d → all → schema) and causes (no data yet, narrow range, disabled features, wrong dir, retention pruning).
- Env overrides for diagnostics (`TIMEMD_DATA_DIR`, `SCREENTIME_DB_PATH`).
- Permission boundaries: CLI grants nothing; browser history may need Full Disk Access; input tracking needs explicit enablement.
- Symptom→action table (command-not-found, UI conflict, missing binary, DB open failure, empty web/media/input, SQL column error).

---

## 11. Documented capability summary (docs/cli.md)

- Install (app symlink + PATH, `make install-cli`), jq-formatted usage examples.
- Argument mapping rules and common date-range vocabulary.
- Canonical vs alias naming; `call` to bypass aliases.
- Data location table + overrides.
- SQL mode restrictions and attached-db aliases.
- Coding-agent section: skill list + recommended pattern (schema/list-commands first → built-ins → sql only for uncovered questions → treat JSON as private).
- Core-command table (~25 rows) mirroring the catalog above.

## 12. Findings / discrepancies observed during review

| Severity | Location | Finding |
| --- | --- | --- |
| low | `skills/timemd-cli-input/SKILL.md` SQL examples | Examples query `event_time` / `event_type` columns; actual schema (per `get_schema` and handlers) uses `ts` (epoch REAL) and `kind` INTEGER in `inp.mouse_events`. Copying these examples verbatim would error. |
| low | `skills/timemd-cli-sql/SKILL.md` web-usage template | Uses `u.metadata_title`, which is not among columns listed by `get_schema` for `usage`. May fail depending on actual DB schema. |
| info | `Tools.swift` (`get_top_typed_keys`) | Catalog description promises "a human-readable label per key code", but the handler (`Handlers.topTypedKeys`) returns only `key_code` + `count`. Description/implementation drift. |
| info | `main.swift` (`coerceCLIValue`) | Bare flags coerce to bool `true`, but `Args.string()` only accepts String/NSNumber, so a bare boolean flag passed where a string is expected is ignored (falls back to defaults) rather than erroring. |
| info | `Range.swift` | Unparseable `since` values silently fall back to 7 days instead of erroring — can mask typos. |
| info | `Database.queryReadOnlyRaw` | Semicolon rejection is textual; a `;` inside a SQL string literal is rejected too (conservative but surprising). |
| info | `Handlers.metadataHashBreakdown` | Deliberately omits the dedup clause applied everywhere else — appropriate for its diagnostic purpose but worth knowing when comparing totals. |

No blockers found; all documentation claims about modes (help, list-commands, call, sql/query, alias dispatch), install mechanism, env overrides, and JSON contract match the implementation.

## 13. Residual risks

- Skill SQL templates referencing non-schema columns (`event_time`, `event_type`, `metadata_title`) could produce runtime errors for agents that copy them verbatim.
- Silent 7-day fallback for malformed date specifiers may yield confidently-wrong-looking results.
- The CLI exposes sensitive behavioral data (typed words/keys); mitigations exist only at the skill/documentation layer, not enforced in code.
