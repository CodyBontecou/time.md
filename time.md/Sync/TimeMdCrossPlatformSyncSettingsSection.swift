import AppKit
import SwiftUI

struct TimeMdCrossPlatformSyncSettingsSection: View {
    @State private var endpoint = TimeMdCrossPlatformSyncStore.endpoint
    @State private var isConfigured = false
    @State private var automaticSyncEnabled = TimeMdCrossPlatformSyncStore.isEnabled
    @State private var isWorking = false
    @State private var statusText = "Not configured"
    @State private var devices: [TimeMdCrossPlatformDevice] = []
    @State private var pairingPresentation: PairingPresentation?
    @State private var showResetConfirmation = false

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 16) {
                header

                if isConfigured {
                    configuredControls
                } else {
                    setupControls
                }

                if let lastSync = TimeMdCrossPlatformSyncStore.lastSyncAt {
                    Label("Last synced \(lastSync.formatted(date: .abbreviated, time: .shortened))", systemImage: "checkmark.circle")
                        .font(.system(size: 11))
                        .foregroundColor(BrutalTheme.textSecondary)
                }
                if let lastError = TimeMdCrossPlatformSyncStore.lastError, !lastError.isEmpty {
                    Label(lastError, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11))
                        .foregroundColor(BrutalTheme.warning)
                        .textSelection(.enabled)
                }
            }
        }
        .task { await refreshConfiguration() }
        .sheet(item: $pairingPresentation) { presentation in
            pairingSheet(presentation)
        }
        .confirmationDialog(
            "Delete encrypted sync space?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Space and Disconnect", role: .destructive) {
                Task { await disconnect() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deleting the space removes all encrypted snapshots and disconnects every paired Android device. There is no key recovery.")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.icloud.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundColor(BrutalTheme.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(BrutalTheme.accentMuted))

            VStack(alignment: .leading, spacing: 5) {
                Text("Cross-Platform Sync")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(BrutalTheme.textPrimary)
                Text("Exchange Mac and Android daily usage through a ciphertext-only relay. App names, domains, durations, and the encryption key are encrypted before leaving either device.")
                    .font(.system(size: 13))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)
            statusPill
        }
    }

    private var statusPill: some View {
        Text(statusText)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(isConfigured ? BrutalTheme.positive : BrutalTheme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule().fill((isConfigured ? BrutalTheme.positive : BrutalTheme.textSecondary).opacity(0.12))
            )
    }

    private var setupControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A sync space is accountless. This Mac creates the encryption key, then transfers it directly to Android in a short-lived QR pairing code.")
                .font(.system(size: 12))
                .foregroundColor(BrutalTheme.textSecondary)

            HStack(spacing: 10) {
                TextField("https://sync.timemd.app", text: $endpoint)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Cross-platform sync server URL")

                Button("Create Sync Space") {
                    Task { await createSpace() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var configuredControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Automatic Sync")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Updates today’s device snapshot while time.md is running.")
                        .font(.system(size: 11))
                        .foregroundColor(BrutalTheme.textSecondary)
                }
                Spacer()
                Toggle("", isOn: $automaticSyncEnabled)
                    .labelsHidden()
                    .onChange(of: automaticSyncEnabled) { _, enabled in
                        TimeMdCrossPlatformSyncStore.isEnabled = enabled
                        if enabled {
                            TimeMdCrossPlatformSyncScheduler.shared.scheduleSync(after: .seconds(2))
                        }
                    }
            }

            HStack(spacing: 10) {
                Button("Pair Android") {
                    Task { await createPairingCode() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)

                Button("Sync Now") {
                    Task { await syncNow() }
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)

                Button("Refresh Devices") {
                    Task { await refreshDevices() }
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)

                Spacer()

                Button("Disconnect…", role: .destructive) {
                    showResetConfirmation = true
                }
                .buttonStyle(.plain)
                .foregroundColor(BrutalTheme.danger)
                .disabled(isWorking)
            }

            if !devices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PAIRED DEVICES")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(BrutalTheme.textTertiary)
                    ForEach(devices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: device.platform.lowercased().contains("android") ? "smartphone" : "desktopcomputer")
                            Text(device.platform.lowercased().contains("android") ? "Android" : "Mac")
                                .font(.system(size: 12, weight: .semibold))
                            Text(String(device.deviceId.suffix(8)))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(BrutalTheme.textTertiary)
                            Spacer()
                            if device.revoked == true {
                                Text("Replaced")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(BrutalTheme.textTertiary)
                            } else {
                                if let lastSeen = device.lastSeen {
                                    Text("Seen \(lastSeen)")
                                        .font(.system(size: 10))
                                        .foregroundColor(BrutalTheme.textTertiary)
                                }
                                if !device.platform.lowercased().contains("mac") {
                                    Button("Revoke", role: .destructive) {
                                        Task { await revoke(device) }
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: .semibold))
                                    .disabled(isWorking)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pairingSheet(_ presentation: PairingPresentation) -> some View {
        VStack(spacing: 18) {
            Text("Pair Android")
                .font(.system(size: 22, weight: .bold))
            Text("In the Android app, open Data → Cross-Platform Sync → Scan Mac QR. This code expires at \(presentation.expiresAt).")
                .font(.system(size: 13))
                .foregroundColor(BrutalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            TimeMdPairingQRCodeView(value: presentation.code)
                .padding(14)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))

            HStack {
                Button("Copy Pairing Code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(presentation.code, forType: .string)
                }
                .buttonStyle(.bordered)
                Button("Done") { pairingPresentation = nil }
                    .buttonStyle(.borderedProminent)
            }
            Text("The QR contains the encryption key. Treat it like a password and only scan it on a device you trust.")
                .font(.system(size: 10))
                .foregroundColor(BrutalTheme.textTertiary)
        }
        .padding(28)
        .frame(width: 520)
    }

    private func refreshConfiguration() async {
        do {
            let configuration = try TimeMdCrossPlatformSyncService.shared.configuration()
            isConfigured = configuration != nil
            automaticSyncEnabled = TimeMdCrossPlatformSyncStore.isEnabled
            statusText = configuration == nil ? "Not configured" : "Encrypted"
            if configuration != nil {
                await refreshDevices()
            }
        } catch {
            statusText = "Needs attention"
            TimeMdCrossPlatformSyncStore.lastError = error.localizedDescription
        }
    }

    private func createSpace() async {
        await performWork {
            _ = try await TimeMdCrossPlatformSyncService.shared.createSpace(endpoint: endpoint)
            isConfigured = true
            automaticSyncEnabled = true
            statusText = "Encrypted"
            await refreshDevices()
        }
    }

    private func createPairingCode() async {
        await performWork {
            let result = try await TimeMdCrossPlatformSyncService.shared.createPairingBundle()
            pairingPresentation = PairingPresentation(
                code: try result.bundle.encodedCode(),
                expiresAt: result.expiresAt
            )
        }
    }

    private func syncNow() async {
        await performWork {
            let result = try await TimeMdCrossPlatformSyncService.shared.syncToday()
            statusText = result.rejectedSnapshots == 0 ? "Synced" : "Synced with warnings"
        }
    }

    private func refreshDevices() async {
        await performWork {
            devices = try await TimeMdCrossPlatformSyncService.shared.devices()
        }
    }

    private func revoke(_ device: TimeMdCrossPlatformDevice) async {
        await performWork {
            try await TimeMdCrossPlatformSyncService.shared.revokeDevice(deviceId: device.deviceId)
            devices = try await TimeMdCrossPlatformSyncService.shared.devices()
        }
    }

    private func disconnect() async {
        await performWork {
            try await TimeMdCrossPlatformSyncService.shared.disconnect()
            isConfigured = false
            automaticSyncEnabled = false
            devices = []
            statusText = "Not configured"
        }
    }

    private func performWork(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await operation()
            TimeMdCrossPlatformSyncStore.lastError = nil
        } catch {
            statusText = "Needs attention"
            TimeMdCrossPlatformSyncStore.lastError = error.localizedDescription
        }
    }
}

private struct PairingPresentation: Identifiable {
    let id = UUID()
    var code: String
    var expiresAt: String
}
