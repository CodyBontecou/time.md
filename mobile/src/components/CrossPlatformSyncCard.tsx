import { useState } from 'react';
import { Alert, StyleSheet, Text, View } from 'react-native';
import { colors, radius, spacing, typography } from '../theme/geist';
import { Button } from './Button';
import { Card } from './Card';
import { PairingScanner } from './PairingScanner';
import { SectionHeader } from './SectionHeader';
import { Toggle } from './Toggle';

export type CrossPlatformSyncSummary = {
  lastSyncLabel: string;
  uploadedEntries: number;
  pulledSnapshots: number;
  rejectedSnapshots: number;
};

type CrossPlatformSyncCardProps = {
  supported: boolean;
  configured: boolean;
  automaticSync: boolean;
  busy: boolean;
  summary: CrossPlatformSyncSummary | null;
  error: string | null;
  onAutomaticSyncChange: (enabled: boolean) => void;
  onPair: (code: string) => Promise<void>;
  onSync: () => void;
  onDisconnect: () => void;
};

export function CrossPlatformSyncCard({
  supported,
  configured,
  automaticSync,
  busy,
  summary,
  error,
  onAutomaticSyncChange,
  onPair,
  onSync,
  onDisconnect,
}: CrossPlatformSyncCardProps) {
  const [showScanner, setShowScanner] = useState(false);

  async function pair(code: string) {
    try {
      await onPair(code);
      setShowScanner(false);
      Alert.alert('Android Paired', 'Encrypted Mac ↔ Android sync is ready.');
    } catch (pairingError) {
      Alert.alert('Pairing Failed', pairingError instanceof Error ? pairingError.message : 'Could not pair this Android device.');
    }
  }

  return (
    <>
      <Card>
        <SectionHeader
          eyebrow="Cross-Platform Sync"
          title="Mac + Android"
          description="Accountless, end-to-end encrypted daily usage sync. The relay stores ciphertext and routing metadata, never readable app names, domains, durations, or encryption keys."
        />

        {!supported ? (
          <View style={styles.notice}>
            <Text style={styles.body}>Cross-platform sync requires the Android development or production build. It is unavailable in Expo Go and on iOS.</Text>
          </View>
        ) : configured ? (
          <View style={styles.content}>
            <View style={styles.preferenceRow}>
              <View style={styles.preferenceCopy}>
                <Text style={styles.preferenceTitle}>Automatic Sync</Text>
                <Text style={styles.body}>Push today’s Android snapshot and pull Mac activity while time.md is running.</Text>
              </View>
              <Toggle
                accessibilityLabel="Automatic cross-platform sync"
                onValueChange={onAutomaticSyncChange}
                value={automaticSync}
              />
            </View>

            <View style={styles.actions}>
              <Button disabled={busy} onPress={onSync}>{busy ? 'Syncing…' : 'Sync Now'}</Button>
              <Button disabled={busy} onPress={() => setShowScanner(true)} variant="secondary">Pair Again</Button>
              <Button disabled={busy} onPress={onDisconnect} variant="tertiary">Disconnect</Button>
            </View>

            {summary ? (
              <View style={styles.stats}>
                <SyncStat label="Last Sync" value={summary.lastSyncLabel} />
                <SyncStat label="Uploaded" value={`${summary.uploadedEntries} entries`} />
                <SyncStat label="Mac Snapshots" value={`${summary.pulledSnapshots}`} />
              </View>
            ) : null}
          </View>
        ) : (
          <View style={styles.content}>
            <View style={styles.notice}>
              <Text style={styles.preferenceTitle}>Pair from the Mac app</Text>
              <Text style={styles.body}>On Mac, open Settings → Device Sync, create a sync space, and choose Pair Android.</Text>
            </View>
            <Button disabled={busy} onPress={() => setShowScanner(true)}>Scan Mac QR</Button>
          </View>
        )}

        {error ? <Text style={styles.error}>{error}</Text> : null}
        {summary?.rejectedSnapshots ? (
          <Text style={styles.warning}>Ignored {summary.rejectedSnapshots} snapshot{summary.rejectedSnapshots === 1 ? '' : 's'} that could not be authenticated.</Text>
        ) : null}
      </Card>

      <PairingScanner
        busy={busy}
        onCancel={() => setShowScanner(false)}
        onPair={pair}
        visible={showScanner}
      />
    </>
  );
}

function SyncStat({ label, value }: { label: string; value: string }) {
  return (
    <View style={styles.stat}>
      <Text style={styles.statLabel}>{label}</Text>
      <Text style={styles.statValue}>{value}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  content: { marginTop: spacing[4], gap: spacing[3] },
  notice: {
    marginTop: spacing[4],
    padding: spacing[3],
    gap: spacing[1],
    borderRadius: radius.md,
    backgroundColor: colors.gray100,
  },
  preferenceRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[3],
  },
  preferenceCopy: { flex: 1, gap: spacing[1] },
  preferenceTitle: { ...typography.heading14, color: colors.gray1000 },
  body: { ...typography.copy13, color: colors.gray800 },
  actions: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing[2] },
  stats: { flexDirection: 'row', gap: spacing[2] },
  stat: {
    flex: 1,
    minWidth: 90,
    padding: spacing[2],
    borderRadius: radius.sm,
    backgroundColor: colors.gray100,
  },
  statLabel: { ...typography.label12, color: colors.gray700 },
  statValue: { ...typography.heading14, color: colors.gray1000 },
  error: { ...typography.copy13, color: colors.red700, marginTop: spacing[3] },
  warning: { ...typography.copy13, color: colors.amber700, marginTop: spacing[2] },
});
