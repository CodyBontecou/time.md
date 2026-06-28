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
/visualizations/overview-trends/overview/warm-console-colors/
```

## Supported color schemes

The site palette picker mirrors real `timemd` Obsidian plugin `colorScheme` / `palette` values, which in turn mirror the macOS app themes from `time.md/DesignSystem/BrutalTheme.swift`:

- `theme` (follow Obsidian/site theme)
- `time-md`
- `monochrome`
- `warm-console`
- `graphite-violet`
- `system`
- `editor-dark`
- `midnight`
- `daybreak`

These are implemented in the plugin source at `/Users/codybontecou/projects/obsidian-plugin-hub/obsidian-timemd/src/themePresets.ts`, then bundled into `site/assets/timemd-plugin-visualizations.js`.
