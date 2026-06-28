# Visualization Bundle

The website visualization studio renders the same embed code used by the time.md Obsidian plugin.

## Source of truth

Plugin source lives at:

```text
/Users/codybontecou/projects/obsidian-plugin-hub/obsidian-timemd
```

The website bundle is generated from that plugin source:

```text
site/assets/timemd-plugin-visualizations.js
```

Do **not** hand-edit `site/assets/timemd-plugin-visualizations.js`. Regenerate it from the plugin source.

## Regenerate

From this repo:

```bash
npm run visualizations:bundle
npm run visualizations:seo
```

Or run both:

```bash
npm run visualizations:build
```

To use a different plugin checkout:

```bash
TIMEMD_OBSIDIAN_PLUGIN_REPO=/path/to/obsidian-timemd npm run visualizations:bundle
```

## Public page

The studio lives at:

```text
site/visualizations/index.html
```

It exposes crawlable share URLs in this shape:

```text
/visualizations/{data-filter}/{visualization-id}/{palette}/
```

Example:

```text
/visualizations/overview-trends/overview/blue-colors/
```
