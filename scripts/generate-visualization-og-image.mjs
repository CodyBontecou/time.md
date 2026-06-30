#!/usr/bin/env node
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { spawn } from "node:child_process";
import os from "node:os";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");
const siteRoot = path.join(projectRoot, "site");
const customizerPath = path.join(siteRoot, "assets", "visualization-customizer.js");
const pluginPath = path.join(siteRoot, "assets", "timemd-plugin-visualizations.js");
const pluginStylesPath = path.join(siteRoot, "assets", "timemd-plugin-styles.css");
const iconPath = path.join(siteRoot, "app-icon.png");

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

const colorSchemeSlugs = {
  theme: "theme-colors",
  "time-md": "time-md-colors",
  monochrome: "monochrome-colors",
  "warm-console": "warm-console-colors",
  "graphite-violet": "graphite-violet-colors",
  system: "system-colors",
  "editor-dark": "editor-dark-colors",
  midnight: "midnight-colors",
  daybreak: "daybreak-colors"
};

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

function parseArgs(argv) {
  const args = { viz: "overview", colors: "time-md", theme: "dark", out: "" };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (!arg.startsWith("--")) continue;
    const [rawKey, rawValue] = arg.slice(2).split("=", 2);
    const key = rawKey === "color" || rawKey === "colorScheme" ? "colors" : rawKey;
    args[key] = rawValue ?? argv[++i] ?? "";
  }
  if (args.theme !== "dark" && args.theme !== "light") throw new Error("--theme must be dark or light");
  if (!colorSchemeSlugs[args.colors]) throw new Error(`Unknown --colors value: ${args.colors}`);
  return args;
}

function decodeJsString(value) {
  return value.replace(/\\(["\\/bfnrt])/g, (_match, char) => ({ '"': '"', "\\": "\\", "/": "/", b: "\b", f: "\f", n: "\n", r: "\r", t: "\t" })[char] || char);
}

function extractVisualization(source, id) {
  const re = /viz\("((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*"((?:\\"|[^"])*)",\s*\[[^\]]*\],\s*(\{[^\n]*?\})\)/g;
  let match;
  while ((match = re.exec(source))) {
    const item = {
      id: decodeJsString(match[1]),
      label: decodeJsString(match[2]),
      category: decodeJsString(match[3]),
      description: decodeJsString(match[4]),
      configSource: match[5]
    };
    if (item.id === id) return item;
  }
  throw new Error(`Visualization not found in visualization-customizer.js: ${id}`);
}

function extractFunctionSource(source, functionName) {
  const marker = `function ${functionName}(`;
  const start = source.indexOf(marker);
  if (start === -1) throw new Error(`Function not found in visualization-customizer.js: ${functionName}`);
  const braceStart = source.indexOf("{", start);
  let depth = 0;
  let inString = null;
  let escaped = false;
  for (let i = braceStart; i < source.length; i += 1) {
    const char = source[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (char === "\\") escaped = true;
      else if (char === inString) inString = null;
      continue;
    }
    if (char === '"' || char === "'" || char === "`") {
      inString = char;
      continue;
    }
    if (char === "{") depth += 1;
    if (char === "}") {
      depth -= 1;
      if (depth === 0) return source.slice(start, i + 1);
    }
  }
  throw new Error(`Could not parse function source: ${functionName}`);
}

function defaultOutputPath(viz, colors, theme) {
  return path.join(siteRoot, "assets", "visualization-og", viz.id, `${colorSchemeSlugs[colors]}-${theme}-theme.png`);
}

function htmlForOgCard({ viz, sampleReportSource, colors, theme }) {
  const isDark = theme === "dark";
  const categoryLabel = categoryLabels[viz.category] || viz.category;
  const titleCategoryLabel = categoryLabel.replace(/\b[a-z]/g, (char) => char.toUpperCase());
  const surface = isDark ? "#000000" : "#ffffff";
  const panel = isDark ? "#000000" : "#ffffff";
  const chartBg = isDark ? "#050505" : "#ffffff";
  const text = isDark ? "#ededed" : "#171717";
  const muted = isDark ? "#a0a0a0" : "#4d4d4d";
  const faint = isDark ? "#878787" : "#8f8f8f";
  const border = isDark ? "#ffffff21" : "#0000001a";
  const accent = colors === "warm-console" ? "#e64218" : colors === "graphite-violet" ? "#8f6df6" : colors === "midnight" ? "#82aaff" : colors === "daybreak" ? "#4876d6" : colors === "monochrome" ? (isDark ? "#ededed" : "#171717") : "#006bff";
  const shadow = isDark ? "0 1px 2px rgba(0,0,0,.16)" : "0 2px 2px rgba(0,0,0,.04)";
  const pluginHref = pathToFileURL(pluginPath).href;
  const stylesHref = pathToFileURL(pluginStylesPath).href;
  const iconHref = pathToFileURL(iconPath).href;

  return `<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=1200, initial-scale=1">
  <title>${viz.label} OG Preview</title>
  <link rel="stylesheet" href="${stylesHref}">
  <script src="${pluginHref}"></script>
  <style>
    @font-face { font-family: "Geist Sans"; font-style: normal; font-weight: 100 900; font-display: swap; src: url("https://cdn.jsdelivr.net/npm/geist@1.3.1/dist/fonts/geist-sans/Geist-Variable.woff2") format("woff2"); }
    @font-face { font-family: "Geist Mono"; font-style: normal; font-weight: 100 900; font-display: swap; src: url("https://cdn.jsdelivr.net/npm/geist@1.3.1/dist/fonts/geist-mono/GeistMono-Variable.woff2") format("woff2"); }
    * { box-sizing: border-box; }
    html, body { width: 1200px; height: 630px; margin: 0; overflow: hidden; }
    body {
      font-family: "Geist Sans", ui-sans-serif, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      color: ${text};
      background: ${surface};
      padding: 40px;
      --background-primary: ${panel};
      --background-secondary: ${chartBg};
      --background-modifier-border: ${border};
      --text-normal: ${text};
      --text-muted: ${muted};
      --text-faint: ${faint};
      --interactive-accent: ${accent};
      --color-accent: ${accent};
      --text-accent: ${accent};
      --color-red: #ef4444;
      --color-green: #22c55e;
      --color-yellow: #eab308;
      --color-blue: #3b82f6;
      --color-purple: #a855f7;
    }
    .frame { width: 1120px; height: 550px; display: grid; grid-template-columns: 416px 1fr; gap: 32px; border: 1px solid ${border}; border-radius: 16px; background: ${panel}; box-shadow: ${shadow}; overflow: hidden; }
    .copy { min-width: 0; display: flex; flex-direction: column; justify-content: flex-start; gap: 88px; padding: 28px 32px; border-right: 1px solid ${border}; background: ${panel}; }
    .brand { display: flex; align-items: center; gap: 12px; color: ${text}; font-size: 24px; font-weight: 600; line-height: 32px; letter-spacing: -0.96px; }
    .brand img { width: 48px; height: 48px; border-radius: 12px; }
    .brand span span { display: block; color: ${muted}; font-family: "Geist Mono"; font-size: 12px; font-weight: 400; line-height: 16px; letter-spacing: 0; }
    .eyebrow { display: block; margin-bottom: 16px; color: ${accent}; font-family: "Geist Mono"; font-size: 13px; font-weight: 400; line-height: 20px; }
    h1 { margin: 0; color: ${text}; font-size: 56px; font-weight: 600; line-height: 56px; letter-spacing: -3.36px; }
    p { width: 360px; margin: 24px 0 0; color: ${muted}; font-size: 30px; font-weight: 400; line-height: 42px; letter-spacing: -0.6px; }
    .chart-column { min-width: 0; display: flex; flex-direction: column; padding: 32px 32px 32px 0; }
    .chart-header { display: flex; align-items: center; justify-content: space-between; margin-bottom: 16px; color: ${muted}; font-family: "Geist Mono"; font-size: 13px; line-height: 20px; }
    .palette { display: inline-flex; align-items: center; gap: 8px; }
    .swatch { width: 10px; height: 10px; border-radius: 9999px; background: ${accent}; box-shadow: 0 0 0 1px ${border}; }
    .chart-wrap { position: relative; flex: 1; display: flex; align-items: center; justify-content: center; min-width: 0; border: 1px solid ${border}; border-radius: 16px; background: ${chartBg}; overflow: hidden; padding: 22px; }
    .timemd-website-preview { width: 640px; max-height: 470px; transform: scale(.94); transform-origin: center; }
    .timemd-embed { max-width: 640px; }
  </style>
</head>
<body class="theme-${theme}" data-viz-palette="${colors}">
  <main class="frame">
    <section class="copy">
      <div class="brand"><img src="${iconHref}" alt=""><span>time.md<span>timemd.app</span></span></div>
      <div>
        <div class="eyebrow">${titleCategoryLabel}</div>
        <h1>${viz.label}</h1>
        <p>${viz.description}</p>
      </div>
    </section>
    <section class="chart-column">
      <div class="chart-header"><span>Obsidian Plugin Preview</span><span class="palette"><span class="swatch"></span>${colorSchemeLabels[colors] || colors} / ${theme}</span></div>
      <div class="chart-wrap"><div id="preview" class="timemd-website-preview"></div></div>
    </section>
  </main>
  <script>
    ${sampleReportSource}
    function applyCreateOptions(el, options) {
      if (!options) return;
      if (typeof options === "string") { el.className = options; return; }
      if (options.cls) el.className = Array.isArray(options.cls) ? options.cls.join(" ") : options.cls;
      if (options.text !== undefined) el.textContent = String(options.text);
      if (options.attr) Object.keys(options.attr).forEach((key) => el.setAttribute(key, String(options.attr[key])));
    }
    window.activeWindow = window;
    window.activeDocument = document;
    HTMLElement.prototype.empty = HTMLElement.prototype.empty || function () { this.replaceChildren(); };
    HTMLElement.prototype.createDiv = HTMLElement.prototype.createDiv || function (options) { const el = document.createElement("div"); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.createSpan = HTMLElement.prototype.createSpan || function (options) { const el = document.createElement("span"); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.createEl = HTMLElement.prototype.createEl || function (tag, options) { const el = document.createElement(tag); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.addClass = HTMLElement.prototype.addClass || function (className) { String(className || "").split(/\s+/).filter(Boolean).forEach((name) => this.classList.add(name)); };
    HTMLElement.prototype.removeClass = HTMLElement.prototype.removeClass || function (className) { String(className || "").split(/\s+/).filter(Boolean).forEach((name) => this.classList.remove(name)); };
    Element.prototype.setText = Element.prototype.setText || function (text) { this.textContent = String(text); return this; };
    Element.prototype.setAttr = Element.prototype.setAttr || function (name, value) { this.setAttribute(name, String(value)); return this; };

    const api = window.TimeMdPluginVisualizations;
    if (!api) throw new Error("TimeMdPluginVisualizations was not loaded");
    const config = Object.assign({}, ${viz.configSource}, { colorScheme: "${colors}", height: Math.min(Number((${viz.configSource}).height) || 360, 440) });
    const store = api.createStore(sampleReport());
    api.renderEmbed(document.getElementById("preview"), store, config);
    window.__OG_READY__ = true;
  </script>
</body>
</html>`;
}

const args = parseArgs(process.argv.slice(2));
const customizerSource = await fs.readFile(customizerPath, "utf8");
const viz = extractVisualization(customizerSource, args.viz);
const sampleReportSource = extractFunctionSource(customizerSource, "sampleReport");
const outPath = path.resolve(siteRoot, args.out || defaultOutputPath(viz, args.colors, args.theme));
await fs.mkdir(path.dirname(outPath), { recursive: true });
await fs.rm(outPath, { force: true });

const tempDir = await fs.mkdtemp(path.join(os.tmpdir(), "timemd-og-"));
const tempHtmlPath = path.join(tempDir, `${viz.id}-${args.colors}-${args.theme}.html`);
await fs.writeFile(tempHtmlPath, htmlForOgCard({ viz, sampleReportSource, colors: args.colors, theme: args.theme }));

const chromePath = process.env.CHROME_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const userDataDir = path.join(tempDir, "chrome-profile");
const chromeArgs = [
  "--headless=new",
  "--disable-gpu",
  "--hide-scrollbars",
  "--no-first-run",
  "--no-default-browser-check",
  "--allow-file-access-from-files",
  `--user-data-dir=${userDataDir}`,
  "--window-size=1200,630",
  "--force-device-scale-factor=1",
  "--timeout=3000",
  "--run-all-compositor-stages-before-draw",
  `--screenshot=${outPath}`,
  pathToFileURL(tempHtmlPath).href
];

async function waitForScreenshot(filePath, child, timeoutMs = 15000) {
  const startedAt = Date.now();
  let stderr = "";
  let stdout = "";
  child.stderr.on("data", (chunk) => { stderr += chunk.toString(); });
  child.stdout.on("data", (chunk) => { stdout += chunk.toString(); });

  while (Date.now() - startedAt < timeoutMs) {
    try {
      const stat = await fs.stat(filePath);
      if (stat.size > 0) {
        await new Promise((resolve) => setTimeout(resolve, 250));
        if (!child.killed) child.kill("SIGTERM");
        return;
      }
    } catch {
      // Keep waiting for Chrome to write the screenshot.
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }

  if (!child.killed) child.kill("SIGKILL");
  throw new Error(`Chrome screenshot timed out.\n${stderr || stdout}`);
}

const chrome = spawn(chromePath, chromeArgs, { stdio: ["ignore", "pipe", "pipe"] });
chrome.on("error", (error) => { throw error; });
await waitForScreenshot(outPath, chrome);
await new Promise((resolve) => chrome.once("close", resolve));

await fs.rm(tempDir, { recursive: true, force: true });
console.log(`Generated ${path.relative(siteRoot, outPath)}`);
console.log(`Visualization: ${viz.label} (${viz.id}), ${args.colors} colors, ${args.theme} theme`);
