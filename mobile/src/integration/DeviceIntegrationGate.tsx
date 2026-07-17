import * as FileSystem from 'expo-file-system';
import { type ReactNode, useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Linking,
  Platform,
  SafeAreaView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import {
  getICloudAccountStatus,
  runICloudIntegrationTest,
} from '../services/iCloudSync';
import { getScreenTimeProvider } from '../services/screenTime';
import { readNativeScreenTimeForIntegration } from '../services/screenTime/nativeProvider';
import {
  overallDeviceIntegrationStatus,
  parseDeviceIntegrationRequest,
  validateScreenTimeUsage,
  type DeviceIntegrationCheck,
  type DeviceIntegrationRequest,
  type DeviceIntegrationResult,
} from './deviceIntegration';

export const DEVICE_INTEGRATION_RESULT_FILE = 'timemd-integration-result.json';

type RequestState = DeviceIntegrationRequest | null | undefined;

export function DeviceIntegrationGate({ children }: { children: ReactNode }) {
  const [request, setRequest] = useState<RequestState>(undefined);

  useEffect(() => {
    if (!__DEV__) {
      setRequest(null);
      return undefined;
    }

    let active = true;
    void Linking.getInitialURL().then((url) => {
      if (active) {
        setRequest(parseDeviceIntegrationRequest(url));
      }
    }).catch(() => {
      if (active) {
        setRequest(null);
      }
    });

    const subscription = Linking.addEventListener('url', ({ url }) => {
      const nextRequest = parseDeviceIntegrationRequest(url);
      if (nextRequest) {
        setRequest(nextRequest);
      }
    });

    return () => {
      active = false;
      subscription.remove();
    };
  }, []);

  if (request === undefined) {
    return (
      <SafeAreaView style={styles.screen}>
        <ActivityIndicator accessibilityLabel="Loading time.md" />
      </SafeAreaView>
    );
  }

  if (__DEV__ && request) {
    return <DeviceIntegrationDiagnostics key={request.runId} request={request} />;
  }

  return children;
}

function DeviceIntegrationDiagnostics({ request }: { request: DeviceIntegrationRequest }) {
  const started = useRef(false);
  const [checks, setChecks] = useState<DeviceIntegrationCheck[]>([]);
  const [status, setStatus] = useState<'running' | DeviceIntegrationResult['status']>('running');
  const [writeFailed, setWriteFailed] = useState(false);

  useEffect(() => {
    if (started.current) {
      return;
    }
    started.current = true;

    let active = true;
    void runDeviceIntegration(request, (nextChecks) => {
      if (active) {
        setChecks([...nextChecks]);
      }
    }).then(async (result) => {
      if (!active) {
        return;
      }
      setChecks(result.checks);
      setStatus(result.status);

      const directory = FileSystem.documentDirectory;
      if (!directory) {
        setWriteFailed(true);
        return;
      }

      try {
        await FileSystem.writeAsStringAsync(
          `${directory}${DEVICE_INTEGRATION_RESULT_FILE}`,
          JSON.stringify(result),
          { encoding: FileSystem.EncodingType.UTF8 },
        );
      } catch {
        if (active) {
          setWriteFailed(true);
        }
      }
    });

    return () => {
      active = false;
    };
  }, [request]);

  const displayStatus = writeFailed ? 'fail' : status;

  return (
    <SafeAreaView style={styles.screen}>
      <View style={styles.card}>
        <Text style={styles.eyebrow}>DEBUG DEVICE TEST</Text>
        <Text style={styles.title}>Native integration diagnostics</Text>
        <Text
          accessibilityLabel={`Device integration ${displayStatus}`}
          style={[styles.status, styles[`status_${displayStatus}`]]}
          testID="device-integration-status"
        >
          {displayStatus === 'running' ? 'RUNNING' : displayStatus.toUpperCase()}
        </Text>
        <Text style={styles.description}>
          Results are privacy-redacted. App names, websites, usage totals, device identifiers, and CloudKit payloads are never written to the test report.
        </Text>
        {checks.map((check) => (
          <View key={check.id} style={styles.checkRow}>
            <Text style={styles.checkName}>{check.id}</Text>
            <Text style={styles.checkStatus}>{check.status.toUpperCase()}</Text>
          </View>
        ))}
        {writeFailed ? (
          <Text style={styles.error} testID="device-integration-write-error">
            FAIL: result file could not be written
          </Text>
        ) : null}
        {status === 'running' ? <ActivityIndicator style={styles.spinner} /> : null}
      </View>
    </SafeAreaView>
  );
}

async function runDeviceIntegration(
  request: DeviceIntegrationRequest,
  reportProgress: (checks: DeviceIntegrationCheck[]) => void,
): Promise<DeviceIntegrationResult> {
  const checks: DeviceIntegrationCheck[] = [];
  const add = (check: DeviceIntegrationCheck) => {
    checks.push(check);
    reportProgress(checks);
  };
  const provider = getScreenTimeProvider();

  add({
    id: 'screenTime.nativeModule',
    status: provider.kind === 'native' ? 'pass' : 'fail',
    code: provider.kind === 'native' ? 'loaded' : 'mockProvider',
  });

  if (provider.kind === 'native') {
    try {
      const authorization = await provider.getAuthorizationStatus();
      add({
        id: 'screenTime.authorization',
        status: authorization === 'authorized' ? 'pass' : 'fail',
        code: authorization,
      });

      if (authorization === 'authorized') {
        try {
          const read = await readNativeScreenTimeForIntegration(new Date());
          validateScreenTimeUsage(
            read.usage,
            read.detailedUsage,
            { startMs: read.startMs, endMs: read.endMs },
            request.expectedIdentifier,
          ).forEach(add);
        } catch {
          add({ id: 'screenTime.read', status: 'fail', code: 'nativeReadFailed' });
        }
      }
    } catch {
      add({ id: 'screenTime.authorization', status: 'fail', code: 'statusReadFailed' });
    }
  }

  ensureCheck(checks, 'screenTime.authorization', add);

  if (request.testCloudKit) {
    if (Platform.OS !== 'ios') {
      add({ id: 'cloudKit.platform', status: 'fail', code: 'iosRequired' });
    } else {
      try {
        const accountStatus = await getICloudAccountStatus();
        add({
          id: 'cloudKit.account',
          status: accountStatus === 'available' ? 'pass' : 'fail',
          code: accountStatus,
        });

        if (accountStatus === 'available') {
          const probe = await runICloudIntegrationTest(request.runId);
          addProbeCheck('cloudKit.encryptedRoundTrip', probe.encryptedRoundTrip, probe.errorCode, add);
          addProbeCheck('cloudKit.query', probe.queryWorked, probe.errorCode, add);
          addProbeCheck('cloudKit.upsert', probe.upsertWorked, probe.errorCode, add);
          addProbeCheck('cloudKit.cleanup', probe.cleanupWorked, probe.errorCode, add);
        }
      } catch {
        add({ id: 'cloudKit.probe', status: 'fail', code: 'nativeProbeFailed' });
      }
    }
  }

  if (request.expectedIdentifier) {
    ensureCheck(checks, 'screenTime.expectedAggregateProbe', add);
    ensureCheck(checks, 'screenTime.expectedDetailedProbe', add);
  }
  if (request.testCloudKit && Platform.OS === 'ios') {
    ensureCheck(checks, 'cloudKit.account', add);
    ensureCheck(checks, 'cloudKit.encryptedRoundTrip', add);
    ensureCheck(checks, 'cloudKit.query', add);
    ensureCheck(checks, 'cloudKit.upsert', add);
    ensureCheck(checks, 'cloudKit.cleanup', add);
  }

  return {
    schema: 'tech.isolated.timemd.device-integration.v1',
    runId: request.runId,
    platform: Platform.OS === 'ios' ? 'ios' : 'android',
    status: overallDeviceIntegrationStatus(checks),
    completedAt: new Date().toISOString(),
    checks,
  };
}

function ensureCheck(
  checks: DeviceIntegrationCheck[],
  id: string,
  add: (check: DeviceIntegrationCheck) => void,
) {
  if (!checks.some((check) => check.id === id)) {
    add({ id, status: 'fail', code: 'notRun' });
  }
}

function addProbeCheck(
  id: string,
  passed: boolean,
  errorCode: string | undefined,
  add: (check: DeviceIntegrationCheck) => void,
) {
  add({
    id,
    status: passed ? 'pass' : 'fail',
    code: passed ? 'verified' : sanitizeProbeErrorCode(errorCode),
  });
}

function sanitizeProbeErrorCode(value: string | undefined): string {
  if (!value || !/^[A-Za-z0-9._-]{1,80}$/.test(value)) {
    return 'failed';
  }
  return value;
}

const styles = StyleSheet.create({
  screen: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: '#f5f5f5',
    padding: 20,
  },
  card: {
    width: '100%',
    maxWidth: 620,
    borderRadius: 18,
    backgroundColor: '#ffffff',
    padding: 22,
    gap: 12,
  },
  eyebrow: {
    color: '#666666',
    fontSize: 12,
    fontWeight: '700',
    letterSpacing: 1.2,
  },
  title: {
    color: '#111111',
    fontSize: 24,
    fontWeight: '700',
  },
  status: {
    alignSelf: 'flex-start',
    borderRadius: 999,
    overflow: 'hidden',
    paddingHorizontal: 12,
    paddingVertical: 6,
    fontSize: 13,
    fontWeight: '800',
  },
  status_running: { backgroundColor: '#e8e8e8', color: '#333333' },
  status_pass: { backgroundColor: '#dff7e8', color: '#126b36' },
  status_fail: { backgroundColor: '#fde5e5', color: '#9b1c1c' },
  status_inconclusive: { backgroundColor: '#fff0cc', color: '#805b00' },
  description: {
    color: '#555555',
    fontSize: 14,
    lineHeight: 20,
  },
  checkRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    borderTopColor: '#eeeeee',
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingTop: 10,
  },
  checkName: { color: '#222222', flex: 1, fontSize: 13 },
  checkStatus: { color: '#555555', fontSize: 12, fontWeight: '700' },
  error: { color: '#9b1c1c', fontSize: 13, fontWeight: '700' },
  spinner: { marginTop: 6 },
});
