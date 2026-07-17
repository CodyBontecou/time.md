#!/usr/bin/env node

import { readFile } from 'node:fs/promises';

const args = parseArgs(process.argv.slice(2));
if (!args.file || !args.runId || !args.platform) {
  usage();
}

let result;
try {
  result = JSON.parse(await readFile(args.file, 'utf8'));
} catch {
  fail('Result file is missing or is not valid JSON.');
}

const allowedTopLevelKeys = new Set(['schema', 'runId', 'platform', 'status', 'completedAt', 'checks']);
const allowedCheckKeys = new Set(['id', 'status', 'code']);
assertObject(result, 'Result must be an object.');
assertExactKeys(result, allowedTopLevelKeys, 'Result contains an unexpected field.');
assert(result.schema === 'tech.isolated.timemd.device-integration.v1', 'Unexpected result schema.');
assert(result.runId === args.runId, 'Result run ID does not match this invocation.');
assert(result.platform === args.platform, 'Result platform does not match this invocation.');
assert(['pass', 'fail', 'inconclusive'].includes(result.status), 'Invalid overall status.');
assert(typeof result.completedAt === 'string' && !Number.isNaN(Date.parse(result.completedAt)), 'Invalid completion time.');
assert(Array.isArray(result.checks) && result.checks.length >= 2, 'Result does not contain enough checks.');

const checkIds = new Set();
for (const check of result.checks) {
  assertObject(check, 'Each check must be an object.');
  assertExactKeys(check, allowedCheckKeys, 'A check contains an unexpected field.');
  assert(typeof check.id === 'string' && /^[A-Za-z0-9.]{1,80}$/.test(check.id), 'Invalid check ID.');
  assert(!checkIds.has(check.id), `Duplicate check ID: ${check.id}`);
  assert(['pass', 'fail', 'inconclusive'].includes(check.status), `Invalid status for ${check.id}.`);
  assert(typeof check.code === 'string' && /^[A-Za-z0-9._-]{1,80}$/.test(check.code), `Invalid code for ${check.id}.`);
  checkIds.add(check.id);
}

assert(checkIds.has('screenTime.nativeModule'), 'Native module check is missing.');
assert(checkIds.has('screenTime.authorization'), 'Authorization check is missing.');
if (args.requireProbe) {
  assert(checkIds.has('screenTime.expectedAggregateProbe'), 'Deterministic aggregate Screen Time probe check is missing.');
  assert(checkIds.has('screenTime.expectedDetailedProbe'), 'Deterministic detailed Screen Time probe check is missing.');
}
if (args.requireCloudKit) {
  for (const id of [
    'cloudKit.account',
    'cloudKit.encryptedRoundTrip',
    'cloudKit.query',
    'cloudKit.upsert',
    'cloudKit.cleanup',
  ]) {
    assert(checkIds.has(id), `Required CloudKit check is missing: ${id}`);
  }
}

const computedStatus = result.checks.some((check) => check.status === 'fail')
  ? 'fail'
  : result.checks.some((check) => check.status === 'inconclusive')
    ? 'inconclusive'
    : 'pass';
assert(result.status === computedStatus, 'Overall status does not match the individual checks.');

for (const check of result.checks) {
  console.log(`${check.status.toUpperCase().padEnd(12)} ${check.id} (${check.code})`);
}
console.log(`\nDevice integration result: ${computedStatus.toUpperCase()}`);

if (computedStatus === 'fail') {
  process.exit(1);
}
if (computedStatus === 'inconclusive') {
  process.exit(2);
}

function parseArgs(values) {
  const parsed = { requireCloudKit: false, requireProbe: false };
  for (let index = 0; index < values.length; index += 1) {
    const value = values[index];
    if (value === '--file') parsed.file = values[++index];
    else if (value === '--run-id') parsed.runId = values[++index];
    else if (value === '--platform') parsed.platform = values[++index];
    else if (value === '--require-cloudkit') parsed.requireCloudKit = true;
    else if (value === '--require-probe') parsed.requireProbe = true;
    else usage();
  }
  return parsed;
}

function assertObject(value, message) {
  assert(value && typeof value === 'object' && !Array.isArray(value), message);
}

function assertExactKeys(value, allowed, message) {
  assert(Object.keys(value).every((key) => allowed.has(key)), message);
}

function assert(condition, message) {
  if (!condition) fail(message);
}

function fail(message) {
  console.error(`Device integration validation failed: ${message}`);
  process.exit(1);
}

function usage() {
  console.error('Usage: validate-result.mjs --file PATH --run-id ID --platform ios|android [--require-cloudkit] [--require-probe]');
  process.exit(64);
}
