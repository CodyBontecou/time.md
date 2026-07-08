import AsyncStorage from '@react-native-async-storage/async-storage';
import { useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  SafeAreaView,
  ScrollView,
  StatusBar,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { Button } from './src/components/Button';
import { Card } from './src/components/Card';
import { SectionHeader } from './src/components/SectionHeader';
import { Toggle } from './src/components/Toggle';
import { defaultTargets } from './src/data/trackedTargets';
import {
  buildWeeklySeries,
  calculateCost,
  currencySymbols,
  dailyProjection,
  formatCurrency,
  formatDuration,
  sumMinutes,
} from './src/domain/cost';
import { importBrowserHistoryFile, type BrowserHistoryImportSummary } from './src/services/browserHistory';
import { ensureNotificationPermissions, scheduleDailyDigest, sendTestDigest } from './src/services/notifications';
import { getScreenTimeProvider, type ScreenTimeAuthorization } from './src/services/screenTime';
import { colors, radius, spacing, typography } from './src/theme/geist';
import type { CurrencyCode, TrackedTarget } from './src/types';

const SETTINGS_KEY = 'scrollcost.settings.v1';
const currencies: CurrencyCode[] = ['INR', 'USD', 'EUR', 'GBP'];

type PersistedSettings = {
  hourlyValue: string;
  currency: CurrencyCode;
  dailyLimitHours: string;
  digestTime: string;
  targets: Array<Pick<TrackedTarget, 'id' | 'enabled' | 'minutes' | 'deviceMinutes' | 'historyMinutes'>>;
};

function parsePositiveNumber(value: string, fallback: number): number {
  const parsed = Number(value.replace(/,/g, '').trim());
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback;
}

function parseDigestTime(value: string): { hour: number; minute: number; label: string } {
  const match = /^(\d{1,2}):(\d{2})$/.exec(value.trim());
  const rawHour = match ? Number(match[1]) : 21;
  const rawMinute = match ? Number(match[2]) : 30;
  const hour = Math.min(23, Math.max(0, rawHour));
  const minute = Math.min(59, Math.max(0, rawMinute));

  return {
    hour,
    minute,
    label: `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`,
  };
}

function mergePersistedTargets(overrides: PersistedSettings['targets'] | undefined): TrackedTarget[] {
  if (!overrides) {
    return defaultTargets;
  }

  const byId = new Map(overrides.map((target) => [target.id, target]));
  return defaultTargets.map((target) => {
    const override = byId.get(target.id);
    if (!override) {
      return target;
    }

    return {
      ...target,
      enabled: typeof override.enabled === 'boolean' ? override.enabled : target.enabled,
      minutes: typeof override.minutes === 'number' ? override.minutes : target.minutes,
      deviceMinutes: typeof override.deviceMinutes === 'number' ? override.deviceMinutes : target.deviceMinutes,
      historyMinutes: typeof override.historyMinutes === 'number' ? override.historyMinutes : target.historyMinutes,
    };
  });
}

function nonHistoryMinutes(target: TrackedTarget): number {
  return target.deviceMinutes ?? Math.max(0, target.minutes - (target.historyMinutes ?? 0));
}

function withDeviceMinutes(target: TrackedTarget, deviceMinutes: number): TrackedTarget {
  const historyMinutes = target.historyMinutes ?? 0;
  return {
    ...target,
    deviceMinutes,
    minutes: deviceMinutes + historyMinutes,
  };
}

function withHistoryMinutes(target: TrackedTarget, historyMinutes: number): TrackedTarget {
  const deviceMinutes = nonHistoryMinutes(target);
  return {
    ...target,
    historyMinutes,
    minutes: deviceMinutes + historyMinutes,
  };
}

function authorizationLabel(kind: 'native' | 'mock', authorization: ScreenTimeAuthorization): string {
  if (kind === 'mock') {
    return 'Demo Feed';
  }

  switch (authorization) {
    case 'authorized':
      return 'Live Device';
    case 'authorizedLimited':
      return 'iOS Limited';
    case 'denied':
      return 'Permission Needed';
    case 'notDetermined':
      return 'Enable Access';
    case 'unavailable':
      return 'Unavailable';
  }
}

function canReadNativeUsage(kind: 'native' | 'mock', authorization: ScreenTimeAuthorization): boolean {
  return kind === 'mock' || authorization === 'authorized';
}

function screenTimeAccessMessage(authorization: ScreenTimeAuthorization): string {
  if (Platform.OS === 'android') {
    return 'Choose ScrollCost in Usage Access, turn access on, then return and sync again.';
  }

  if (authorization === 'authorizedLimited') {
    return 'Screen Time permission is granted, but iOS has not granted app-and-website usage data access. Rebuild/reinstall with the Family Controls App and Website Usage entitlement and a matching provisioning profile, then request access again.';
  }

  return 'Grant Screen Time data access, then return and sync again.';
}

export default function App() {
  const provider = useMemo(() => getScreenTimeProvider(), []);
  const [targets, setTargets] = useState<TrackedTarget[]>(defaultTargets);
  const [hourlyValue, setHourlyValue] = useState('300');
  const [currency, setCurrency] = useState<CurrencyCode>('INR');
  const [dailyLimitHours, setDailyLimitHours] = useState('2');
  const [digestTime, setDigestTime] = useState('21:30');
  const [authorization, setAuthorization] = useState<ScreenTimeAuthorization>('notDetermined');
  const [historyImportSummary, setHistoryImportSummary] = useState<BrowserHistoryImportSummary | null>(null);
  const [hydrated, setHydrated] = useState(false);
  const [syncing, setSyncing] = useState(false);
  const [importingHistory, setImportingHistory] = useState(false);

  const rate = parsePositiveNumber(hourlyValue, 0);
  const limitMinutes = Math.round(parsePositiveNumber(dailyLimitHours, 0) * 60);
  const totalMinutes = sumMinutes(targets);
  const totalCost = calculateCost(totalMinutes, rate);
  const projectionMinutes = dailyProjection(totalMinutes);
  const projectionCost = calculateCost(projectionMinutes, rate);
  const weeklySeries = buildWeeklySeries(Math.max(totalMinutes, 60));
  const maxWeeklyMinutes = Math.max(...weeklySeries.map((point) => point.minutes));
  const maxTargetMinutes = Math.max(1, ...targets.map((target) => target.minutes));
  const progress = limitMinutes > 0 ? Math.min(totalMinutes / limitMinutes, 1) : 0;
  const overLimit = limitMinutes > 0 && totalMinutes > limitMinutes;
  const digest = parseDigestTime(digestTime);
  const apps = targets.filter((target) => target.type === 'app');
  const websites = targets.filter((target) => target.type === 'website');
  const activeTargetCount = targets.filter((target) => target.enabled).length;
  const needsNativeAccess = provider.kind === 'native' && !canReadNativeUsage(provider.kind, authorization);
  const statusLabel = authorizationLabel(provider.kind, authorization);
  const accessButtonLabel = authorization === 'authorizedLimited' ? 'Complete Access' : 'Enable Access';

  useEffect(() => {
    let mounted = true;

    async function hydrateSettings() {
      try {
        const stored = await AsyncStorage.getItem(SETTINGS_KEY);
        if (!stored || !mounted) {
          return;
        }

        const parsed = JSON.parse(stored) as Partial<PersistedSettings>;
        if (typeof parsed.hourlyValue === 'string') {
          setHourlyValue(parsed.hourlyValue);
        }
        if (parsed.currency && currencies.includes(parsed.currency)) {
          setCurrency(parsed.currency);
        }
        if (typeof parsed.dailyLimitHours === 'string') {
          setDailyLimitHours(parsed.dailyLimitHours);
        }
        if (typeof parsed.digestTime === 'string') {
          setDigestTime(parsed.digestTime);
        }
        setTargets(mergePersistedTargets(parsed.targets));
      } catch (error) {
        console.warn('Failed to hydrate ScrollCost settings', error);
      } finally {
        if (mounted) {
          setHydrated(true);
        }
      }
    }

    hydrateSettings();
    provider.getAuthorizationStatus().then(setAuthorization).catch(() => setAuthorization('unavailable'));

    return () => {
      mounted = false;
    };
  }, [provider]);

  useEffect(() => {
    if (!hydrated) {
      return;
    }

    const settings: PersistedSettings = {
      hourlyValue,
      currency,
      dailyLimitHours,
      digestTime,
      targets: targets.map(({ id, enabled, minutes, deviceMinutes, historyMinutes }) => ({
        id,
        enabled,
        minutes,
        deviceMinutes,
        historyMinutes,
      })),
    };

    AsyncStorage.setItem(SETTINGS_KEY, JSON.stringify(settings)).catch((error) => {
      console.warn('Failed to persist ScrollCost settings', error);
    });
  }, [currency, dailyLimitHours, digestTime, hourlyValue, hydrated, targets]);

  async function syncUsage() {
    setSyncing(true);
    try {
      const latestAuthorization = await provider.getAuthorizationStatus();
      setAuthorization(latestAuthorization);

      if (!canReadNativeUsage(provider.kind, latestAuthorization)) {
        Alert.alert(
          Platform.OS === 'ios' && latestAuthorization === 'authorizedLimited'
            ? 'Screen Time Permission Is Limited'
            : 'Screen Time Access Needed',
          screenTimeAccessMessage(latestAuthorization),
          [
            { text: 'Cancel', style: 'cancel' },
            { text: 'Open Settings', onPress: () => void provider.openSettings?.() },
          ],
        );
        return;
      }

      const usage = await provider.getDailyUsage(new Date(), targets);
      setTargets((currentTargets) =>
        currentTargets.map((target) => {
          const sample = usage.find((item) => item.targetId === target.id);
          return sample ? withDeviceMinutes(target, sample.minutes) : target;
        }),
      );
    } catch (error) {
      Alert.alert('Sync Failed', 'Screen-time data could not be refreshed. Try again in a moment.');
    } finally {
      setSyncing(false);
    }
  }

  async function handleEnableAccess() {
    setSyncing(true);
    try {
      const nextAuthorization = await provider.requestAuthorization();
      setAuthorization(nextAuthorization);

      if (canReadNativeUsage(provider.kind, nextAuthorization)) {
        await syncUsage();
        return;
      }

      Alert.alert(
        Platform.OS === 'ios' && nextAuthorization === 'authorizedLimited'
          ? 'Screen Time Permission Is Limited'
          : 'Finish Permission Setup',
        screenTimeAccessMessage(nextAuthorization),
      );
    } catch (error) {
      Alert.alert('Access Failed', 'Screen-time access could not be requested. Try again from system settings.');
    } finally {
      setSyncing(false);
    }
  }

  function toggleTarget(targetId: string, enabled: boolean) {
    setTargets((currentTargets) =>
      currentTargets.map((target) => (target.id === targetId ? { ...target, enabled } : target)),
    );
  }

  async function handleImportBrowserHistory() {
    setImportingHistory(true);
    try {
      const picked = await importBrowserHistoryFile(new Date(), targets);
      if (picked.canceled) {
        return;
      }

      setHistoryImportSummary(picked.result.summary);
      setTargets((currentTargets) =>
        currentTargets.map((target) => withHistoryMinutes(target, picked.result.minutesByTargetId[target.id] ?? 0)),
      );

      Alert.alert(
        'Browser History Imported',
        `${picked.result.summary.matchedVisits} visits matched your tracked domains for ${picked.result.summary.selectedDayLabel}.`,
      );
    } catch (error) {
      Alert.alert('Import Failed', 'Choose a CSV, JSON, HTML, or text export that contains browser history URLs.');
    } finally {
      setImportingHistory(false);
    }
  }

  async function handleScheduleDigest() {
    if (provider.kind === 'native' && provider.scheduleDailyDigest) {
      const notificationsGranted = await ensureNotificationPermissions();
      if (!notificationsGranted) {
        Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily ScrollCost digest.');
        return;
      }

      const scheduled = await provider.scheduleDailyDigest({
        hour: digest.hour,
        minute: digest.minute,
        hourlyValue: rate,
        currencySymbol: currencySymbols[currency],
        targets,
      });

      if (scheduled) {
        setDigestTime(digest.label);
        Alert.alert('Digest Scheduled', `ScrollCost will calculate live device usage every day at ${digest.label}.`);
        return;
      }
    }

    const notificationId = await scheduleDailyDigest({
      cost: totalCost,
      currency,
      minutes: totalMinutes,
      hour: digest.hour,
      minute: digest.minute,
    });

    if (!notificationId) {
      Alert.alert('Notifications Disabled', 'Enable notifications in Settings to receive the daily ScrollCost digest.');
      return;
    }

    setDigestTime(digest.label);
    Alert.alert('Digest Scheduled', `ScrollCost will send your scrolling cost every day at ${digest.label}.`);
  }

  async function handleSendPreview() {
    const sent = await sendTestDigest(totalCost, currency, totalMinutes);
    Alert.alert(sent ? 'Preview Sent' : 'Notifications Disabled', sent ? 'Check your notification shade.' : 'Enable notifications to send a preview.');
  }

  return (
    <SafeAreaView style={styles.safeArea}>
      <StatusBar barStyle="dark-content" />
      <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={styles.keyboardView}>
        <ScrollView contentContainerStyle={styles.content} showsVerticalScrollIndicator={false}>
          <View style={styles.header}>
            <View style={styles.brandRow}>
              <View style={styles.brandMark}>
                <Text style={styles.brandMarkText}>$</Text>
              </View>
              <View style={styles.brandCopy}>
                <Text style={styles.appName}>ScrollCost</Text>
                <Text style={styles.appSubtitle}>Put a number on the feed.</Text>
              </View>
            </View>
            <Button
              onPress={needsNativeAccess ? handleEnableAccess : syncUsage}
              variant={needsNativeAccess ? 'primary' : 'secondary'}
              disabled={syncing}
              style={styles.syncButton}
            >
              {syncing ? 'Syncing…' : needsNativeAccess ? accessButtonLabel : 'Sync Screen Time'}
            </Button>
          </View>

          <Card style={styles.heroCard}>
            <View style={styles.heroTopRow}>
              <View style={styles.heroCopy}>
                <Text style={styles.eyebrow}>Today’s Scroll Spend</Text>
                <Text style={styles.heroAmount}>{formatCurrency(totalCost, currency)}</Text>
                <Text style={styles.heroDescription}>
                  {formatDuration(totalMinutes)} across {activeTargetCount} tracked apps and websites at {currencySymbols[currency]}
                  {rate.toLocaleString()}/hour
                </Text>
              </View>
              <View style={styles.statusBadge}>
                <View
                  style={[
                    styles.statusDot,
                    authorization === 'authorized' ? styles.statusDotOn : authorization === 'denied' ? styles.statusDotDanger : styles.statusDotMuted,
                  ]}
                />
                <Text style={styles.statusBadgeText}>{statusLabel}</Text>
              </View>
            </View>

            <View style={styles.progressBlock}>
              <View style={styles.progressLabels}>
                <Text style={styles.progressLabel}>Daily Budget</Text>
                <Text style={[styles.progressValue, overLimit ? styles.dangerText : null]}>
                  {limitMinutes > 0
                    ? overLimit
                      ? `${formatDuration(totalMinutes - limitMinutes)} over`
                      : `${formatDuration(limitMinutes - totalMinutes)} left`
                    : 'No limit set'}
                </Text>
              </View>
              <View style={styles.progressTrack}>
                <View style={[styles.progressFill, { width: `${progress * 100}%` }, overLimit ? styles.progressFillDanger : null]} />
              </View>
            </View>

            <View style={styles.statGrid}>
              <Stat label="Projected Today" value={formatCurrency(projectionCost, currency)} detail={formatDuration(projectionMinutes)} />
              <Stat label="Notification" value={digest.label} detail="Daily digest" />
              <Stat label="Tracked" value={`${activeTargetCount}`} detail="Apps + sites" />
            </View>

            <View style={styles.quoteBox}>
              <Text style={styles.quoteText}>“Once you put a number on what an hour is worth, scrolling gets harder to justify.”</Text>
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Tracked Apps"
              title="Social App Cost"
              description="Toggle the apps that should count toward the end-of-day money digest."
            />
            <View style={styles.targetList}>
              {apps.map((target) => (
                <TargetRow
                  key={target.id}
                  currency={currency}
                  hourlyValue={rate}
                  maxMinutes={maxTargetMinutes}
                  onToggle={(enabled) => toggleTarget(target.id, enabled)}
                  target={target}
                />
              ))}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Websites"
              title="Scrollable Domains"
              description="Use this for Safari, Chrome, or browser-based feeds once website usage is connected."
            />
            <View style={styles.targetList}>
              {websites.map((target) => (
                <TargetRow
                  key={target.id}
                  currency={currency}
                  hourlyValue={rate}
                  maxMinutes={maxTargetMinutes}
                  onToggle={(enabled) => toggleTarget(target.id, enabled)}
                  target={target}
                />
              ))}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Browser History"
              title="Import Website Activity"
              description="Bring in Chrome, Safari, or Takeout history exports to estimate time spent on tracked domains."
            />
            <View style={styles.historyImportBox}>
              <Text style={styles.historyImportText}>
                Mobile operating systems do not allow silent browser-history reads. Import a CSV, JSON, HTML, or text export and ScrollCost will match domains for today.
              </Text>
              <Button onPress={handleImportBrowserHistory} disabled={importingHistory} style={styles.historyImportButton}>
                {importingHistory ? 'Importing…' : 'Import Browser History'}
              </Button>
            </View>
            {historyImportSummary ? (
              <View style={styles.historySummaryGrid}>
                <Stat label="Matched Visits" value={`${historyImportSummary.matchedVisits}`} detail={`${historyImportSummary.selectedDayLabel}`} />
                <Stat label="Estimated Time" value={formatDuration(historyImportSummary.estimatedMinutes)} detail="From history" />
                <Stat label="Source" value={historyImportSummary.source.toUpperCase()} detail={historyImportSummary.fileName} />
              </View>
            ) : null}
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Trend"
              title="7-Day Scroll Cost"
              description="A quick sense of whether the number is moving in the right direction."
            />
            <View style={styles.chartRow}>
              {weeklySeries.map((point) => {
                const barHeight = Math.max(10, (point.minutes / maxWeeklyMinutes) * 116);
                const cost = calculateCost(point.minutes, rate);
                const isToday = point.label === 'Today';

                return (
                  <View key={point.label} style={styles.chartItem}>
                    <Text style={[styles.chartValue, isToday ? styles.chartValueActive : null]}>{formatCurrency(cost, currency)}</Text>
                    <View style={styles.chartTrack}>
                      <View style={[styles.chartBar, { height: barHeight }, isToday ? styles.chartBarActive : null]} />
                    </View>
                    <Text style={[styles.chartLabel, isToday ? styles.chartLabelActive : null]}>{point.label}</Text>
                  </View>
                );
              })}
            </View>
          </Card>

          <Card>
            <SectionHeader
              eyebrow="Settings"
              title="Cost Formula"
              description="ScrollCost multiplies tracked minutes by the hourly value you choose."
            />

            <View style={styles.settingsGroup}>
              <Text style={styles.fieldLabel}>Currency</Text>
              <View style={styles.currencyRow}>
                {currencies.map((item) => {
                  const selected = item === currency;
                  return (
                    <Pressable
                      key={item}
                      accessibilityRole="button"
                      onPress={() => setCurrency(item)}
                      style={[styles.currencyChip, selected ? styles.currencyChipSelected : null]}
                    >
                      <Text style={[styles.currencyChipText, selected ? styles.currencyChipTextSelected : null]}>
                        {currencySymbols[item]} {item}
                      </Text>
                    </Pressable>
                  );
                })}
              </View>
            </View>

            <View style={styles.inputGrid}>
              <Field
                label="Hourly Value"
                onChangeText={setHourlyValue}
                prefix={currencySymbols[currency]}
                value={hourlyValue}
              />
              <Field label="Daily Budget" onChangeText={setDailyLimitHours} suffix="hours" value={dailyLimitHours} />
              <Field label="Digest Time" onChangeText={setDigestTime} placeholder="21:30" value={digestTime} />
            </View>

            <View style={styles.actionRow}>
              <Button onPress={handleScheduleDigest} style={styles.actionButton}>
                Schedule Digest
              </Button>
              <Button onPress={handleSendPreview} variant="secondary" style={styles.actionButton}>
                Send Preview
              </Button>
            </View>
          </Card>

          <Card style={styles.connectorCard}>
            <SectionHeader
              eyebrow="Native Connector"
              title="Ready for Real Screen Time"
              description="This build includes a native provider. Expo Go still uses the demo feed; development and production builds use real platform APIs."
            />
            <View style={styles.connectorRows}>
              <ConnectorRow platform="iOS" detail="FamilyControls authorization and DeviceActivity data reads on iOS 26.4+ with Screen Time data access" />
              <ConnectorRow platform="Android" detail="UsageStatsManager event reads plus a native alarm receiver for live daily digests" />
              <ConnectorRow platform="Websites" detail="iOS DeviceActivity can return web-domain activity; Android and older iOS builds can use explicit browser-history import" />
            </View>
          </Card>

          {!hydrated ? (
            <View style={styles.loadingOverlay}>
              <ActivityIndicator color={colors.gray1000} />
              <Text style={styles.loadingText}>Loading settings…</Text>
            </View>
          ) : null}
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

type StatProps = {
  label: string;
  value: string;
  detail: string;
};

function Stat({ label, value, detail }: StatProps) {
  return (
    <View style={styles.statCard}>
      <Text style={styles.statLabel}>{label}</Text>
      <Text style={styles.statValue}>{value}</Text>
      <Text style={styles.statDetail}>{detail}</Text>
    </View>
  );
}

type FieldProps = {
  label: string;
  value: string;
  onChangeText: (value: string) => void;
  prefix?: string;
  suffix?: string;
  placeholder?: string;
};

function Field({ label, value, onChangeText, prefix, suffix, placeholder }: FieldProps) {
  return (
    <View style={styles.field}>
      <Text style={styles.fieldLabel}>{label}</Text>
      <View style={styles.inputWrapper}>
        {prefix ? <Text style={styles.inputAffix}>{prefix}</Text> : null}
        <TextInput
          keyboardType="decimal-pad"
          onChangeText={onChangeText}
          placeholder={placeholder}
          placeholderTextColor={colors.gray700}
          style={styles.input}
          value={value}
        />
        {suffix ? <Text style={styles.inputAffix}>{suffix}</Text> : null}
      </View>
    </View>
  );
}

type TargetRowProps = {
  target: TrackedTarget;
  hourlyValue: number;
  currency: CurrencyCode;
  maxMinutes: number;
  onToggle: (enabled: boolean) => void;
};

function TargetRow({ target, hourlyValue, currency, maxMinutes, onToggle }: TargetRowProps) {
  const cost = calculateCost(target.enabled ? target.minutes : 0, hourlyValue);
  const width = `${Math.max(5, (target.minutes / maxMinutes) * 100)}%` as `${number}%`;
  const sourceDetail = target.historyMinutes
    ? `${target.subtitle} · ${formatDuration(target.historyMinutes)} web history`
    : target.subtitle;

  return (
    <View style={[styles.targetRow, !target.enabled ? styles.targetRowDisabled : null]}>
      <View style={[styles.targetIcon, { backgroundColor: target.enabled ? target.accent : colors.gray300 }]}>
        <Text style={styles.targetIconText}>{target.icon}</Text>
      </View>
      <View style={styles.targetMiddle}>
        <View style={styles.targetNameRow}>
          <Text style={styles.targetName}>{target.name}</Text>
          <Text style={styles.targetDuration}>{formatDuration(target.minutes)}</Text>
        </View>
        <Text style={styles.targetSubtitle}>{sourceDetail}</Text>
        <View style={styles.targetBarTrack}>
          <View style={[styles.targetBarFill, { width, backgroundColor: target.accent, opacity: target.enabled ? 1 : 0.35 }]} />
        </View>
      </View>
      <View style={styles.targetRight}>
        <Text style={styles.targetCost}>{formatCurrency(cost, currency)}</Text>
        <Toggle value={target.enabled} onValueChange={onToggle} />
      </View>
    </View>
  );
}

type ConnectorRowProps = {
  platform: string;
  detail: string;
};

function ConnectorRow({ platform, detail }: ConnectorRowProps) {
  return (
    <View style={styles.connectorRow}>
      <Text style={styles.connectorPlatform}>{platform}</Text>
      <Text style={styles.connectorDetail}>{detail}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  safeArea: {
    flex: 1,
    backgroundColor: colors.background200,
  },
  keyboardView: {
    flex: 1,
  },
  content: {
    padding: spacing[4],
    paddingBottom: spacing[10],
    gap: spacing[4],
  },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing[3],
    paddingTop: spacing[2],
  },
  brandRow: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[3],
  },
  brandMark: {
    width: 44,
    height: 44,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: radius.md,
    backgroundColor: colors.gray1000,
  },
  brandMarkText: {
    ...typography.heading24,
    color: colors.background100,
  },
  brandCopy: {
    flex: 1,
  },
  appName: {
    ...typography.heading20,
    color: colors.primary,
  },
  appSubtitle: {
    ...typography.copy13,
    color: colors.secondary,
  },
  syncButton: {
    paddingHorizontal: spacing[3],
  },
  heroCard: {
    gap: spacing[6],
  },
  heroTopRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'flex-start',
    gap: spacing[4],
  },
  heroCopy: {
    flex: 1,
    gap: spacing[1],
  },
  eyebrow: {
    ...typography.label12,
    color: colors.blue700,
    fontWeight: '600',
    letterSpacing: 0.6,
    textTransform: 'uppercase',
  },
  heroAmount: {
    fontSize: 56,
    lineHeight: 64,
    fontWeight: '600',
    letterSpacing: -2.8,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  heroDescription: {
    ...typography.copy14,
    color: colors.secondary,
  },
  statusBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[2],
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.full,
    paddingHorizontal: spacing[3],
    paddingVertical: spacing[2],
    backgroundColor: colors.background100,
  },
  statusDot: {
    width: 8,
    height: 8,
    borderRadius: radius.full,
  },
  statusDotOn: {
    backgroundColor: colors.green700,
  },
  statusDotMuted: {
    backgroundColor: colors.amber700,
  },
  statusDotDanger: {
    backgroundColor: colors.red700,
  },
  statusBadgeText: {
    ...typography.label12,
    color: colors.primary,
    fontWeight: '600',
  },
  progressBlock: {
    gap: spacing[2],
  },
  progressLabels: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  progressLabel: {
    ...typography.label13,
    color: colors.secondary,
  },
  progressValue: {
    ...typography.label13,
    color: colors.primary,
    fontWeight: '600',
  },
  dangerText: {
    color: colors.red700,
  },
  progressTrack: {
    height: 10,
    borderRadius: radius.full,
    backgroundColor: colors.gray100,
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
    borderRadius: radius.full,
    backgroundColor: colors.gray1000,
  },
  progressFillDanger: {
    backgroundColor: colors.red700,
  },
  statGrid: {
    flexDirection: 'row',
    gap: spacing[3],
  },
  statCard: {
    flex: 1,
    borderRadius: radius.sm,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    backgroundColor: colors.background200,
    padding: spacing[3],
    gap: spacing[1],
  },
  statLabel: {
    ...typography.label12,
    color: colors.secondary,
  },
  statValue: {
    ...typography.heading16,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  statDetail: {
    ...typography.label12,
    color: colors.gray800,
  },
  quoteBox: {
    borderRadius: radius.sm,
    backgroundColor: colors.blue100,
    padding: spacing[4],
  },
  quoteText: {
    ...typography.copy14,
    color: colors.primary,
  },
  historyImportBox: {
    marginTop: spacing[4],
    gap: spacing[3],
    borderRadius: radius.sm,
    backgroundColor: colors.gray100,
    padding: spacing[4],
  },
  historyImportText: {
    ...typography.copy13,
    color: colors.secondary,
  },
  historyImportButton: {
    alignSelf: 'stretch',
  },
  historySummaryGrid: {
    flexDirection: 'row',
    gap: spacing[3],
    marginTop: spacing[4],
  },
  targetList: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  targetRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[3],
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    padding: spacing[3],
    backgroundColor: colors.background100,
  },
  targetRowDisabled: {
    opacity: 0.62,
  },
  targetIcon: {
    width: 42,
    height: 42,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: radius.sm,
  },
  targetIconText: {
    ...typography.heading16,
    color: colors.background100,
  },
  targetMiddle: {
    flex: 1,
    gap: spacing[1],
  },
  targetNameRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing[2],
  },
  targetName: {
    ...typography.heading14,
    color: colors.primary,
  },
  targetDuration: {
    ...typography.label12,
    color: colors.secondary,
    fontVariant: ['tabular-nums'],
  },
  targetSubtitle: {
    ...typography.copy13,
    color: colors.secondary,
  },
  targetBarTrack: {
    height: 6,
    borderRadius: radius.full,
    overflow: 'hidden',
    backgroundColor: colors.gray100,
  },
  targetBarFill: {
    height: '100%',
    borderRadius: radius.full,
  },
  targetRight: {
    width: 72,
    alignItems: 'flex-end',
    gap: spacing[2],
  },
  targetCost: {
    ...typography.heading14,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  chartRow: {
    height: 184,
    marginTop: spacing[6],
    flexDirection: 'row',
    alignItems: 'flex-end',
    justifyContent: 'space-between',
    gap: spacing[2],
  },
  chartItem: {
    flex: 1,
    alignItems: 'center',
    gap: spacing[2],
  },
  chartValue: {
    ...typography.label12,
    color: colors.gray800,
    fontVariant: ['tabular-nums'],
  },
  chartValueActive: {
    color: colors.primary,
    fontWeight: '600',
  },
  chartTrack: {
    height: 116,
    width: '100%',
    justifyContent: 'flex-end',
    borderRadius: radius.full,
    backgroundColor: colors.gray100,
    overflow: 'hidden',
  },
  chartBar: {
    width: '100%',
    borderRadius: radius.full,
    backgroundColor: colors.gray400,
  },
  chartBarActive: {
    backgroundColor: colors.gray1000,
  },
  chartLabel: {
    ...typography.label12,
    color: colors.secondary,
  },
  chartLabelActive: {
    color: colors.primary,
    fontWeight: '600',
  },
  settingsGroup: {
    marginTop: spacing[4],
    gap: spacing[2],
  },
  fieldLabel: {
    ...typography.label13,
    color: colors.primary,
    fontWeight: '600',
  },
  currencyRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing[2],
  },
  currencyChip: {
    minHeight: 36,
    justifyContent: 'center',
    borderRadius: radius.full,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[3],
  },
  currencyChipSelected: {
    backgroundColor: colors.gray1000,
    borderColor: colors.gray1000,
  },
  currencyChipText: {
    ...typography.button14,
    color: colors.primary,
  },
  currencyChipTextSelected: {
    color: colors.background100,
  },
  inputGrid: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  field: {
    gap: spacing[2],
  },
  inputWrapper: {
    minHeight: 48,
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
    borderColor: colors.grayAlpha400,
    borderRadius: radius.sm,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[3],
  },
  inputAffix: {
    ...typography.label14,
    color: colors.secondary,
  },
  input: {
    flex: 1,
    minHeight: 48,
    ...typography.label16,
    color: colors.primary,
    paddingHorizontal: spacing[2],
    fontVariant: ['tabular-nums'],
  },
  actionRow: {
    flexDirection: 'row',
    gap: spacing[3],
    marginTop: spacing[4],
  },
  actionButton: {
    flex: 1,
  },
  connectorCard: {
    backgroundColor: colors.background100,
  },
  connectorRows: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  connectorRow: {
    borderLeftWidth: 2,
    borderLeftColor: colors.gray1000,
    paddingLeft: spacing[3],
    gap: spacing[1],
  },
  connectorPlatform: {
    ...typography.heading14,
    color: colors.primary,
  },
  connectorDetail: {
    ...typography.copy13,
    color: colors.secondary,
  },
  loadingOverlay: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacing[2],
    paddingVertical: spacing[4],
  },
  loadingText: {
    ...typography.label14,
    color: colors.secondary,
  },
});
