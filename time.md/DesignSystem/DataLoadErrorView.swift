import SwiftUI

/// Error banner with Geist styling.
struct DataLoadErrorView: View {
    let error: Error

    private var isPermissionError: Bool {
        if let dataError = error as? ScreenTimeDataError {
            if case .permissionDenied = dataError {
                return true
            }
        }
        return false
    }

    var body: some View {
        if isPermissionError {
            permissionBanner
        } else {
            genericBanner
        }
    }

    private var permissionBanner: some View {
        Button {
            openFullDiskAccessSettings()
        } label: {
            HStack(spacing: 12) {
                Text("⚠")
                    .font(ScaledFont(size: 18, weight: .black, design: .monospaced))
                    .foregroundStyle(BrutalTheme.warning)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Full Disk Access Required")
                        .geistSectionTitle()
                    Text("Click to open System Settings and grant access.")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                }

                Spacer()

                Image(systemName: "arrow.right")
                    .font(ScaledFont(size: 14, weight: .semibold))
                    .foregroundColor(BrutalTheme.textSecondary)
            }
            .padding(BrutalTheme.space4)
            .geistInsetSurface(cornerRadius: BrutalTheme.cardCornerRadius)
        }
        .buttonStyle(.plain)
    }

    private var genericBanner: some View {
        HStack(spacing: 12) {
            Text("ERR")
                .font(ScaledFont(size: 11, weight: .black, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(BrutalTheme.danger, in: RoundedRectangle(cornerRadius: 4))

            Text(ScreenTimeDataError.message(for: error))
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textSecondary)
                .lineLimit(3)

            Spacer()
        }
        .padding(BrutalTheme.space4)
        .background(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .fill(BrutalTheme.dangerMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .stroke(BrutalTheme.danger.opacity(0.35), lineWidth: BrutalTheme.borderWidth)
        )
    }

    private func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
