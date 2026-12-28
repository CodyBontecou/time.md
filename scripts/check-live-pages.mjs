// A Pages deploy replaces the whole site. The myself.md claim flow is live and buyers use it, but it was deployed
// from uncommitted files, so a deploy from a clean checkout would silently remove it. Stop that here.
import { existsSync } from 'node:fs';

const required = [
  'site/myself-claim.html',
  'site/myself-claim.css',
  'site/myself-claim.js',
  'functions/api/myself-claim.js',
  'functions/api/myself-proof.js',
  'cloudflare/lib/myself-claim.js',
];
const missing = required.filter((file) => !existsSync(file));
if (missing.length > 0) {
  console.error(`Not deploying: these live files are missing from this checkout:\n  ${missing.join('\n  ')}`);
  process.exit(1);
}
