#!/usr/bin/env node
import fs from "node:fs/promises";
import path from "node:path";
import os from "node:os";
import { createRequire } from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");
const siteRoot = path.join(projectRoot, "site");
const defaultPluginRepo = "/Users/codybontecou/projects/obsidian-plugin-hub/obsidian-timemd";
const pluginRepo = path.resolve(process.env.TIMEMD_OBSIDIAN_PLUGIN_REPO || defaultPluginRepo);
const pluginSrc = path.join(pluginRepo, "src");
const outfile = path.join(siteRoot, "assets", "timemd-plugin-visualizations.js");
const stylesOutfile = path.join(siteRoot, "assets", "timemd-plugin-styles.css");

async function assertFile(file) {
  try {
    await fs.access(file);
  } catch (_error) {
    throw new Error(`Required plugin source file missing: ${file}`);
  }
}

function importPath(file) {
  return JSON.stringify(file);
}

async function loadEsbuild() {
  const require = createRequire(import.meta.url);
  const searchPaths = [projectRoot, pluginRepo];
  for (const base of searchPaths) {
    try {
      const resolved = require.resolve("esbuild", { paths: [base] });
      return import(pathToFileURL(resolved).href);
    } catch (_error) {
      // Try the next install location.
    }
  }
  throw new Error("Could not find esbuild. Install it in this project or in the Obsidian plugin repo.");
}

await assertFile(path.join(pluginSrc, "embed.ts"));
await assertFile(path.join(pluginSrc, "store.ts"));
await assertFile(path.join(pluginSrc, "charts.ts"));
await assertFile(path.join(pluginRepo, "styles.css"));

await fs.mkdir(path.dirname(outfile), { recursive: true });
const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), "timemd-viz-bundle-"));
const entry = path.join(tmpDir, "timemd-viz-entry.ts");
const shim = path.join(tmpDir, "obsidian-shim.ts");
const sourceLabel = `${path.basename(pluginRepo)} src/embed`;

await fs.writeFile(shim, `
export class Events {
  private listeners: Record<string, Function[]> = {};
  on(name: string, cb: Function) {
    (this.listeners[name] ||= []).push(cb);
    return { name, cb };
  }
  offref(ref: { name?: string; cb?: Function }) {
    if (!ref?.name || !ref?.cb) return;
    this.listeners[ref.name] = (this.listeners[ref.name] || []).filter((cb) => cb !== ref.cb);
  }
  trigger(name: string, ...args: unknown[]) {
    for (const cb of this.listeners[name] || []) cb(...args);
  }
}
export class MarkdownRenderChild {
  constructor(public containerEl: HTMLElement) {}
  registerEvent(_ref: unknown) {}
  onload() {}
}
export class ItemView {
  contentEl: HTMLElement;
  constructor(_leaf?: unknown) {
    this.contentEl = document.createElement('div');
  }
  registerEvent(_ref: unknown) {}
}
export class WorkspaceLeaf {}
export class Plugin {}
export class TFile {}
export class TFolder { children: unknown[] = []; }
export class TAbstractFile {}
export class Notice {
  constructor(message: string) { console.info(message); }
}
`, "utf8");

await fs.writeFile(entry, `
import { DataStore } from ${importPath(path.join(pluginSrc, "store.ts"))};
import { renderEmbed, parseBlockParams } from ${importPath(path.join(pluginSrc, "embed.ts"))};
import { TIME_MD_COLOR_SCHEMES } from ${importPath(path.join(pluginSrc, "themePresets.ts"))};

interface TimeMdWindow {
  source: string;
  sourceRepo: string;
  generatedBy: string;
  renderEmbed: typeof renderEmbed;
  parseBlockParams: typeof parseBlockParams;
  colorSchemes: typeof TIME_MD_COLOR_SCHEMES;
  createStore: (report: unknown) => DataStore;
}

declare global {
  interface Window { TimeMdPluginVisualizations: TimeMdWindow; activeDocument: Document; activeWindow: Window; }
}

function createStore(report: unknown): DataStore {
  const fakeApp = { vault: {} } as never;
  const store = new DataStore(fakeApp, () => "");
  (store as any).reports = Array.isArray(report) ? report : [report];
  (store as any).lastLoadedAt = new Date("2026-06-28T12:00:00Z");
  (store as any).lastError = null;
  (store as any).skippedFiles = [];
  return store;
}

window.activeDocument = window.document;
window.activeWindow = window;
window.TimeMdPluginVisualizations = {
  source: ${JSON.stringify(sourceLabel)},
  sourceRepo: ${JSON.stringify(pluginRepo)},
  generatedBy: "scripts/build-plugin-visualizations.mjs",
  renderEmbed,
  parseBlockParams,
  colorSchemes: TIME_MD_COLOR_SCHEMES,
  createStore,
};
`, "utf8");

const esbuild = await loadEsbuild();
await esbuild.build({
  entryPoints: [entry],
  bundle: true,
  outfile,
  format: "iife",
  platform: "browser",
  target: "es2018",
  legalComments: "none",
  minify: true,
  sourcemap: true,
  logLevel: "silent",
  banner: {
    js: `// Generated from ${sourceLabel}. Do not edit directly.\n// Run: npm run visualizations:bundle`,
  },
  plugins: [{
    name: "obsidian-shim",
    setup(build) {
      build.onResolve({ filter: /^obsidian$/ }, () => ({ path: shim }));
    },
  }],
});

await fs.copyFile(path.join(pluginRepo, "styles.css"), stylesOutfile);

await fs.rm(tmpDir, { recursive: true, force: true });
console.log(`Bundled plugin visualizations from ${pluginRepo}`);
console.log(`Wrote ${path.relative(projectRoot, outfile)}`);
console.log(`Wrote ${path.relative(projectRoot, stylesOutfile)}`);
