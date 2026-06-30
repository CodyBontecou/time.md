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

## Generate SEO pages

Static pages are generated for every supported visualization/palette URL so link scrapers and search crawlers can read deterministic metadata without executing the studio UI first:

```bash
npm run visualizations:seo
```

The generator:

- mirrors `site/visualizations/index.html` into nested route directories,
- injects visualization-specific `<title>`, canonical, description, Open Graph, Twitter, and JSON-LD metadata,
- points `og:image` / `twitter:image` to a matching generated visualization image when it exists,
- updates `site/sitemap.xml` with canonical `theme-colors` visualization URLs.

## Generate visualization Open Graph images

OG images are generated from the real bundled time.md Obsidian plugin renderer in a headless Chrome screenshot.

Generate one sample image for review:

```bash
npm run visualizations:og:sample
```

Generate a specific image:

```bash
node scripts/generate-visualization-og-image.mjs --viz trend-chart --colors midnight --theme dark
```

Generate the full current dark-theme set:

```bash
npm run visualizations:og
```

Current output shape:

```text
site/assets/visualization-og/{visualization-id}/{palette}-dark-theme.png
```

Example:

```text
site/assets/visualization-og/overview/time-md-colors-dark-theme.png
```

After changing the OG image design or generating new images, re-run `npm run visualizations:seo` so static pages pick up the correct meta image paths.
