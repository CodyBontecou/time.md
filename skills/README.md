# time.md Agent Skills

These agent-agnostic skills document how assistants should use the first-class `timemd` CLI. They follow the common `SKILL.md` structure: YAML frontmatter for discovery plus Markdown instructions for the agent.

## Skills

| Skill | Use when |
| --- | --- |
| `timemd-cli` | Default workflow for querying and summarizing local time.md data with `timemd`. |
| `timemd-cli-sql` | Custom read-only SQL analysis through `timemd sql`. |
| `timemd-cli-reports` | Daily/weekly/productivity reports built from CLI JSON. |
| `timemd-cli-input` | Opt-in input tracking: typed words, keys, cursor heatmaps, input event counts. |
| `timemd-cli-troubleshooting` | Install, PATH, bundled binary, empty data, database path, and permission diagnostics. |

These files intentionally avoid vendor-specific agent assumptions. Any assistant with shell access can apply them.
