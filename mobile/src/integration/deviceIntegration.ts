import type { ScreenTimeDetailedUsage, ScreenTimeUsage } from '../services/screenTime';

export type DeviceIntegrationCheckStatus = 'pass' | 'fail' | 'inconclusive';

export type DeviceIntegrationCheck = {
  id: string;
  status: DeviceIntegrationCheckStatus;
  code: string;
};

export type DeviceIntegrationRequest = {
  runId: string;
  expectedIdentifier?: string;
  testCloudKit: boolean;
};

export type DeviceIntegrationResult = {
  schema: 'tech.isolated.timemd.device-integration.v1';
  runId: string;
  platform: 'ios' | 'android';
  status: DeviceIntegrationCheckStatus;
  completedAt: string;
  checks: DeviceIntegrationCheck[];
};

const RUN_ID_PATTERN = /^[A-Za-z0-9._-]{1,80}$/;
const IDENTIFIER_PATTERN = /^[A-Za-z0-9._-]{1,200}$/;

export function parseDeviceIntegrationRequest(value: string | null): DeviceIntegrationRequest | null {
  if (!value) {
    return null;
  }

  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return null;
  }

  if (url.protocol !== 'timemd:' || url.hostname !== 'integration-test' || url.pathname !== '/run') {
    return null;
  }

  const runId = url.searchParams.get('runId') ?? '';
  if (!RUN_ID_PATTERN.test(runId)) {
    return null;
  }

  const expectedIdentifier = url.searchParams.get('expectedIdentifier')?.trim();
  if (expectedIdentifier && !IDENTIFIER_PATTERN.test(expectedIdentifier)) {
    return null;
  }

  return {
    runId,
    expectedIdentifier: expectedIdentifier || undefined,
    testCloudKit: url.searchParams.get('cloudKit') === '1',
  };
}

export function overallDeviceIntegrationStatus(
  checks: DeviceIntegrationCheck[],
): DeviceIntegrationCheckStatus {
  if (checks.some((check) => check.status === 'fail')) {
    return 'fail';
  }
  if (checks.some((check) => check.status === 'inconclusive')) {
    return 'inconclusive';
  }
  return 'pass';
}

export function validateScreenTimeUsage(
  usage: ScreenTimeUsage[],
  detailedUsage: ScreenTimeDetailedUsage[],
  range: { startMs: number; endMs: number },
  expectedIdentifier?: string,
): DeviceIntegrationCheck[] {
  const checks: DeviceIntegrationCheck[] = [];
  const uniqueTargetIds = new Set(usage.map((item) => item.targetId));
  const aggregateIsValid = usage.every((item) =>
    nonEmpty(item.targetId)
    && nonEmpty(item.identifier)
    && (item.type === 'app' || item.type === 'website')
    && finiteNonnegative(item.minutes)
    && (item.rawMilliseconds === undefined || finiteNonnegative(item.rawMilliseconds))
    && Object.values(item.sourceMinutes ?? {}).every(finiteNonnegative),
  ) && uniqueTargetIds.size === usage.length;

  checks.push({
    id: 'screenTime.aggregateStructure',
    status: aggregateIsValid ? 'pass' : 'fail',
    code: aggregateIsValid ? 'valid' : 'invalid',
  });

  const boundaryToleranceMs = 1_000;
  const detailsAreValid = detailedUsage.every((item) => {
    const hasValidTimes = finiteNumber(item.startMs)
      && finiteNumber(item.endMs)
      && item.startMs >= range.startMs - boundaryToleranceMs
      && item.endMs <= range.endMs + boundaryToleranceMs
      && item.endMs >= item.startMs
      && item.durationMs <= item.endMs - item.startMs + boundaryToleranceMs;

    return nonEmpty(item.identifier)
      && (item.kind === 'application' || item.kind === 'webDomain')
      && finiteNonnegative(item.durationMs)
      && finiteNonnegative(item.minutes)
      && hasValidTimes;
  });

  checks.push({
    id: 'screenTime.detailStructure',
    status: detailsAreValid ? 'pass' : 'fail',
    code: detailsAreValid ? 'valid' : 'invalid',
  });

  if (expectedIdentifier) {
    const expected = expectedIdentifier.toLowerCase();
    const observedInAggregate = usage.some((item) =>
      item.identifier.toLowerCase() === expected
      && ((item.rawMilliseconds ?? 0) > 0 || item.minutes > 0));
    const observedInDetails = detailedUsage.some((item) =>
      item.identifier.toLowerCase() === expected
      && item.durationMs > 0
      && finiteNumber(item.startMs)
      && finiteNumber(item.endMs));
    checks.push({
      id: 'screenTime.expectedAggregateProbe',
      status: observedInAggregate ? 'pass' : 'fail',
      code: observedInAggregate ? 'observed' : 'missing',
    });
    checks.push({
      id: 'screenTime.expectedDetailedProbe',
      status: observedInDetails ? 'pass' : 'fail',
      code: observedInDetails ? 'observed' : 'missing',
    });
  } else {
    const hasData = usage.length > 0 || detailedUsage.length > 0;
    checks.push({
      id: 'screenTime.dataAvailability',
      status: hasData ? 'pass' : 'inconclusive',
      code: hasData ? 'nonempty' : 'empty',
    });
    checks.push({
      id: 'screenTime.detailedAvailability',
      status: detailedUsage.length > 0 ? 'pass' : 'inconclusive',
      code: detailedUsage.length > 0 ? 'nonempty' : 'empty',
    });
  }

  return checks;
}

function nonEmpty(value: string): boolean {
  return value.trim().length > 0;
}

function finiteNumber(value: number | undefined): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

function finiteNonnegative(value: number): boolean {
  return Number.isFinite(value) && value >= 0;
}
