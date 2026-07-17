import { CameraView, type BarcodeScanningResult, useCameraPermissions } from 'expo-camera';
import { useRef, useState } from 'react';
import { Modal, StyleSheet, Text, TextInput, View } from 'react-native';
import { colors, radius, spacing, typography } from '../theme/geist';
import { Button } from './Button';

export type PairingScannerProps = {
  visible: boolean;
  busy: boolean;
  onCancel: () => void;
  onPair: (code: string) => Promise<void>;
};

export function PairingScanner({ visible, busy, onCancel, onPair }: PairingScannerProps) {
  const [permission, requestPermission] = useCameraPermissions();
  const [manualCode, setManualCode] = useState('');
  const scannedRef = useRef(false);

  async function handleBarcode(result: BarcodeScanningResult) {
    if (scannedRef.current || busy || !result.data.startsWith('timemd://sync-pair')) {
      return;
    }
    scannedRef.current = true;
    try {
      await onPair(result.data);
    } finally {
      scannedRef.current = false;
    }
  }

  return (
    <Modal animationType="slide" onRequestClose={onCancel} presentationStyle="pageSheet" visible={visible}>
      <View style={styles.container}>
        <View style={styles.header}>
          <View style={styles.headerCopy}>
            <Text style={styles.eyebrow}>ENCRYPTED DEVICE PAIRING</Text>
            <Text style={styles.title}>Scan the Mac QR</Text>
            <Text style={styles.body}>Open time.md on your Mac, then go to Settings → Device Sync → Pair Android.</Text>
          </View>
          <Button onPress={onCancel} variant="secondary">Cancel</Button>
        </View>

        {!permission?.granted ? (
          <View style={styles.permissionBox}>
            <Text style={styles.body}>Camera access is used only to scan the local pairing QR code.</Text>
            <Button onPress={() => void requestPermission()}>Allow Camera</Button>
          </View>
        ) : (
          <View style={styles.cameraFrame}>
            <CameraView
              barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
              facing="back"
              onBarcodeScanned={(result) => void handleBarcode(result)}
              style={styles.camera}
            />
            <View pointerEvents="none" style={styles.scanGuide} />
          </View>
        )}

        <View style={styles.manualBox}>
          <Text style={styles.manualTitle}>Or paste the pairing code</Text>
          <TextInput
            autoCapitalize="none"
            autoCorrect={false}
            multiline
            onChangeText={setManualCode}
            placeholder="timemd://sync-pair?data=…"
            placeholderTextColor={colors.gray600}
            style={styles.input}
            value={manualCode}
          />
          <Button
            disabled={busy || !manualCode.trim()}
            onPress={() => void onPair(manualCode)}
          >
            {busy ? 'Pairing…' : 'Pair Device'}
          </Button>
        </View>

        <Text style={styles.securityNote}>The QR contains the encryption key. It is saved in Android secure storage and is never sent to the sync relay.</Text>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    backgroundColor: colors.gray100,
    padding: spacing[6],
    gap: spacing[4],
  },
  header: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: spacing[3],
  },
  headerCopy: { flex: 1, gap: spacing[1] },
  eyebrow: { ...typography.label12, fontWeight: '700', color: colors.gray700 },
  title: { ...typography.heading24, color: colors.gray1000 },
  body: { ...typography.copy14, color: colors.gray800 },
  permissionBox: {
    padding: spacing[6],
    borderWidth: 1,
    borderColor: colors.gray400,
    borderRadius: radius.lg,
    backgroundColor: colors.background100,
    gap: spacing[3],
  },
  cameraFrame: {
    flex: 1,
    minHeight: 300,
    overflow: 'hidden',
    borderRadius: radius.lg,
    backgroundColor: colors.gray1000,
  },
  camera: { flex: 1 },
  scanGuide: {
    position: 'absolute',
    width: 230,
    height: 230,
    alignSelf: 'center',
    top: '20%',
    borderWidth: 3,
    borderColor: colors.background100,
    borderRadius: radius.md,
  },
  manualBox: {
    padding: spacing[3],
    borderWidth: 1,
    borderColor: colors.gray400,
    borderRadius: radius.lg,
    backgroundColor: colors.background100,
    gap: spacing[2],
  },
  manualTitle: { ...typography.heading16, color: colors.gray1000 },
  input: {
    minHeight: 64,
    padding: spacing[2],
    borderWidth: 1,
    borderColor: colors.gray500,
    borderRadius: radius.md,
    color: colors.gray1000,
    backgroundColor: colors.gray100,
    fontSize: 12,
  },
  securityNote: { ...typography.label12, color: colors.gray700, textAlign: 'center' },
});
