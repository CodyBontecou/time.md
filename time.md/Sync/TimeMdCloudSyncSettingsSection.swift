import CloudKit
import SwiftUI

struct TimeMdCloudSyncSettingsSection: View {
    @AppStorage(TimeMdCloudSyncStore.enabledKey) private var isEnabled = false
    @State private var accountStatusText = "Not checked"
    @State private var activityText = "Optional encrypted iCloud sync is off by default."
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            syncToggleCard
            statusCard
        }
    }

    private var syncToggleCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "icloud.and.arrow.up.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(BrutalTheme.accent)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(BrutalTheme.accentMuted))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Encrypted iCloud Sync")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text("Sync normalized daily usage snapshots between this direct-distributed Mac app and the time.md iOS companion through your private CloudKit database. No time.md server or account is involved.")
                            .font(.system(size: 13))
                            .foregroundColor(BrutalTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    Toggle("", isOn: $isEnabled)
                        .labelsHidden()
                        .onChange(of: isEnabled) { _, enabled in
                            TimeMdCloudSyncStore.isEnabled = enabled
                            activityText = enabled
                                ? "iCloud sync enabled. time.md will push today's snapshot while the app is running."
                                : "iCloud sync disabled. Existing CloudKit records are left in your iCloud account until you delete them."
                            if enabled {
                                TimeMdCloudSyncScheduler.shared.schedulePush(after: .seconds(3))
                            }
                        }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("Sensitive per-app/session details are stored in CloudKit encrypted fields.", systemImage: "lock.fill")
                    Label("Local tracking still works without iCloud, and sync can be turned off anytime.", systemImage: "desktopcomputer")
                    Label("For strongest end-to-end protection, users should enable Advanced Data Protection for iCloud.", systemImage: "checkmark.shield.fill")
                }
                .font(.system(size: 12))
                .foregroundColor(BrutalTheme.textSecondary)
            }
        }
    }

    private var statusCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Status")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text(activityText)
                            .font(.system(size: 12))
                            .foregroundColor(BrutalTheme.textSecondary)
                    }
                    Spacer()
                    statusPill(accountStatusText)
                }

                HStack(spacing: 10) {
                    Button("Check iCloud") {
                        Task { await checkAccountStatus() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)

                    Button("Push Today") {
                        Task { await pushToday() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking || !isEnabled)

                    Button("Import Today") {
                        Task { await importToday() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking || !isEnabled)
                }

                HStack(spacing: 16) {
                    metadataItem("Device", TimeMdCloudSyncStore.sourceDeviceId)
                    metadataItem("Last Push", formattedDate(TimeMdCloudSyncStore.lastPushAt))
                    metadataItem("Last Import", formattedDate(TimeMdCloudSyncStore.lastImportAt))
                }
            }
        }
    }

    private func checkAccountStatus() async {
        await runWork {
            let status = try await TimeMdCloudKitSyncService.shared.accountStatus()
            accountStatusText = TimeMdCloudKitSyncService.accountStatusDescription(status)
            activityText = status == .available
                ? "iCloud is available for this Apple Account."
                : "iCloud is not currently available: \(accountStatusText)."
        }
    }

    private func pushToday() async {
        await runWork {
            let remote = try await TimeMdCloudKitSyncService.shared.pushToday()
            activityText = "Pushed \(remote.snapshot.entries.count) entries (\(formatDuration(remote.snapshot.totalSeconds))) for \(remote.snapshot.localDay)."
        }
    }

    private func importToday() async {
        await runWork {
            let snapshots = try await TimeMdCloudKitSyncService.shared.fetchSnapshots()
            let imported = try TimeMdCloudSyncSnapshotImporter.importSnapshots(snapshots)
            activityText = "Fetched \(snapshots.count) iCloud snapshot(s) and imported \(imported) remote entries for today."
        }
    }

    private func runWork(_ operation: @escaping () async throws -> Void) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            activityText = error.localizedDescription
        }
    }

    private func statusPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundColor(BrutalTheme.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(BrutalTheme.surface.opacity(0.8)))
            .overlay(Capsule().stroke(BrutalTheme.border.opacity(0.4), lineWidth: 1))
    }

    private func metadataItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func formatDuration(_ totalSeconds: Double) -> String {
        let minutes = max(0, Int((totalSeconds / 60).rounded()))
        let hours = minutes / 60
        let remaining = minutes % 60
        if hours == 0 { return "\(remaining)m" }
        if remaining == 0 { return "\(hours)h" }
        return "\(hours)h \(remaining)m"
    }
}
