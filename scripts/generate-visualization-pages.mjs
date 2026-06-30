#!/usr/bin/env node
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");
const siteRoot = path.join(projectRoot, "site");
const templatePath = path.join(siteRoot, "visualizations", "index.html");
const customizerPath = path.join(siteRoot, "assets", "visualization-customizer.js");
const sitemapPath = path.join(siteRoot, "sitemap.xml");
const siteOrigin = "https://timemd.app";
const lastmod = "2026-06-28";

const categoryLabels = {
  all: "All data",
  Core: "Overview & trends",
  Apps: "Apps & categories",
  Sessions: "Sessions",
  Projects: "Projects",
  Web: "Web history",
  Reports: "Reports",
  Input: "Input tracking"
};

const dataFilterSlugs = {
  all: "all-time-data",
  Core: "overview-trends",
  Apps: "apps-categories",
  Sessions: "sessions-details",
  Projects: "projects-distribution",
  Web: "web-history",
  Reports: "reports-export",
  Input: "input-tracking"
};

const colorSchemes = ["theme", "time-md", "monochrome", "warm-console", "graphite-violet", "system", "editor-dark", "midnight", "daybreak"];
const colorSchemeLabels = {
  theme: "Obsidian",
  "time-md": "time.md",
  monochrome: "Monochrome",
  "warm-console": "Warm Console",
  "graphite-violet": "Graphite Violet",
  system: "System",
  "editor-dark": "Editor Dark",
  midnight: "Midnight",
  daybreak: "Daybreak"
};
const colorSchemeSlugs = Object.fromEntries(colorSchemes.map((scheme) => [scheme, `${scheme}-colors`]));
const iconUrl = `${siteOrigin}/app-icon.png`;

function decodeJsString(value) {
  return value.replace(/\\(["\\/bfnrt])/g, (_match, char) => ({ '"': '"', "\\": "\\", "/": "/", b: "\b", f: "\f", n: "\n", r: "\r", t: "\t" })[char] || char);
}

function extractVisualizations(source) {
  const re = /viz\("((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*\[[^\]]*\],\s*\{/g;
  const items = [];
  let match;
  while ((match = re.exec(source))) {
    items.push({
      id: decodeJsString(match[1]),
      label: decodeJsString(match[2]),
      category: decodeJsString(match[3]),
      description: decodeJsString(match[4])
    });
  }
  if (!items.length) throw new Error("No visualizations found in visualization-customizer.js");
  return items;
}

function escapeHtml(value) {
  return String(value).replace(/[&<>'"]/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;" })[char]);
}

function pagePath(viz, dataFilter, colorScheme = "theme") {
  return `/visualizations/${dataFilterSlugs[dataFilter]}/${viz.id}/${colorSchemeSlugs[colorScheme]}/`;
}

function pageTitle(viz) {
  return `${viz.label} — time.md ${categoryLabels[viz.category] || viz.category} Visualization`;
}

function pageDescription(viz, dataFilter, colorScheme) {
  const paletteDescription = colorScheme === "theme" ? "current palette" : `the ${colorSchemeLabels[colorScheme] || colorScheme} palette`;
  return `${viz.description} Copy the Obsidian timemd block and share this exact ${categoryLabels[dataFilter] || dataFilter} preview with ${paletteDescription}.`;
}

function replaceHead(template, viz, dataFilter, colorScheme, ogImageUrl) {
  const url = `${siteOrigin}${pagePath(viz, dataFilter, colorScheme)}`;
  const title = pageTitle(viz);
  const description = pageDescription(viz, dataFilter, colorScheme);
  const jsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: `time.md ${viz.label} visualization`,
    applicationCategory: "ProductivityApplication",
    operatingSystem: "macOS, Obsidian",
    url,
    description,
    isPartOf: { "@type": "WebSite", name: "time.md", url: siteOrigin },
    keywords: ["Screen Time", "Obsidian", "time.md", "visualization", viz.category, viz.id, colorScheme].join(", ")
  };

  let html = template
    .replace(/<title>.*?<\/title>/s, `<title>${escapeHtml(title)}</title>`)
    .replace(/<meta name="description" content="[^"]*">/, `<meta name="description" content="${escapeHtml(description)}">`)
    .replace(/<link rel="canonical" href="[^"]*">/, `<link rel="canonical" href="${escapeHtml(url)}">`)
    .replace(/<meta property="og:title" content="[^"]*">/, `<meta property="og:title" content="${escapeHtml(title)}">`)
    .replace(/<meta property="og:description" content="[^"]*">/, `<meta property="og:description" content="${escapeHtml(description)}">`)
    .replace(/<meta property="og:url" content="[^"]*">/, `<meta property="og:url" content="${escapeHtml(url)}">`)
    .replace(/<meta property="og:image" content="[^"]*">/, `<meta property="og:image" content="${escapeHtml(ogImageUrl)}">`)
    .replace(/<meta name="twitter:title" content="[^"]*">/, `<meta name="twitter:title" content="${escapeHtml(title)}">`)
    .replace(/<meta name="twitter:description" content="[^"]*">/, `<meta name="twitter:description" content="${escapeHtml(description)}">`)
    .replace(/<meta name="twitter:image" content="[^"]*">/, `<meta name="twitter:image" content="${escapeHtml(ogImageUrl)}">`)
    .replace(/<span class="eyebrow" data-current-category>[\s\S]*?<\/span>/, `<span class="eyebrow" data-current-category>${escapeHtml(categoryLabels[viz.category] || viz.category)}</span>`)
    .replace(/<h1 data-current-title>[\s\S]*?<\/h1>/, `<h1 data-current-title>${escapeHtml(viz.label)}</h1>`)
    .replace(/<p data-current-description>[\s\S]*?<\/p>/, `<p data-current-description>${escapeHtml(viz.description)}</p>`)
    .replace(/<span data-code-label>[\s\S]*?<\/span>/, `<span data-code-label>${escapeHtml(viz.id)}</span>`);

  html = html.replace(/\n  <script type="application\/ld\+json" data-viz-schema>[\s\S]*?<\/script>/, "");
  html = html.replace("\n</head>", `\n  <script type="application/ld+json" data-viz-schema>${JSON.stringify(jsonLd)}</script>\n</head>`);
  return html;
}

async function removeGeneratedPages() {
  const visualizationsRoot = path.join(siteRoot, "visualizations");
  const generatedRoots = new Set(Object.values(dataFilterSlugs));
  const entries = await fs.readdir(visualizationsRoot, { withFileTypes: true });
  await Promise.all(entries.filter((entry) => entry.isDirectory() && generatedRoots.has(entry.name)).map((entry) => fs.rm(path.join(visualizationsRoot, entry.name), { recursive: true, force: true })));
}

async function visualizationOgImageUrl(viz, colorScheme, theme = "dark") {
  const relativePath = `/assets/visualization-og/${viz.id}/${colorSchemeSlugs[colorScheme]}-${theme}-theme.png`;
  try {
    await fs.access(path.join(siteRoot, relativePath));
    return `${siteOrigin}${relativePath}`;
  } catch {
    return iconUrl;
  }
}

async function updateSitemap(visualizations) {
  const sitemap = await fs.readFile(sitemapPath, "utf8");
  const start = "  <!-- BEGIN GENERATED VISUALIZATION URLS -->";
  const end = "  <!-- END GENERATED VISUALIZATION URLS -->";
  const urls = visualizations.map((viz) => {
    const loc = `${siteOrigin}${pagePath(viz, viz.category, "theme")}`;
    return ["  <url>", `    <loc>${escapeHtml(loc)}</loc>`, `    <lastmod>${lastmod}</lastmod>`, "    <changefreq>weekly</changefreq>", "    <priority>0.7</priority>", "  </url>"].join("\n");
  }).join("\n");
  const block = `${start}\n${urls}\n${end}`;
  const markerRe = /\n  <!-- BEGIN GENERATED VISUALIZATION URLS -->[\s\S]*?  <!-- END GENERATED VISUALIZATION URLS -->/;
  const next = markerRe.test(sitemap) ? sitemap.replace(markerRe, `\n${block}`) : sitemap.replace("\n</urlset>", `\n${block}\n</urlset>`);
  await fs.writeFile(sitemapPath, next);
}

const [template, customizer] = await Promise.all([fs.readFile(templatePath, "utf8"), fs.readFile(customizerPath, "utf8")]);
const visualizations = extractVisualizations(customizer);
await removeGeneratedPages();

let written = 0;
for (const viz of visualizations) {
  for (const dataFilter of ["all", viz.category]) {
    for (const colorScheme of colorSchemes) {
      const route = pagePath(viz, dataFilter, colorScheme);
      const dir = path.join(siteRoot, route);
      await fs.mkdir(dir, { recursive: true });
      const ogImageUrl = await visualizationOgImageUrl(viz, colorScheme);
      await fs.writeFile(path.join(dir, "index.html"), replaceHead(template, viz, dataFilter, colorScheme, ogImageUrl));
      written += 1;
    }
  }
}

await updateSitemap(visualizations);
console.log(`Generated ${written} visualization SEO pages for ${visualizations.length} visualizations.`);
