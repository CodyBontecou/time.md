#!/usr/bin/env node

import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const chromiumDirectory = resolve(repositoryRoot, 'browser-extension/chromium');
const firefoxDirectory = resolve(repositoryRoot, 'browser-extension/firefox');
const checkOnly = process.argv.includes('--check');
const sharedAssets = ['service_worker.js', 'blocked.html', 'blocked.js'];

JSON.parse(await readFile(resolve(firefoxDirectory, 'manifest.json'), 'utf8'));

for (const asset of sharedAssets) {
  const source = await readFile(resolve(chromiumDirectory, asset));
  const destinationPath = resolve(firefoxDirectory, asset);

  if (checkOnly) {
    let destination;
    try {
      destination = await readFile(destinationPath);
    } catch {
      throw new Error(`Firefox extension asset is missing: ${asset}. Run npm run browser:firefox:sync.`);
    }
    if (!source.equals(destination)) {
      throw new Error(`Firefox extension asset is stale: ${asset}. Run npm run browser:firefox:sync.`);
    }
  } else {
    await mkdir(dirname(destinationPath), { recursive: true });
    await writeFile(destinationPath, source);
  }
}

console.log(checkOnly ? 'Firefox extension assets are current.' : 'Firefox extension assets synchronized.');
