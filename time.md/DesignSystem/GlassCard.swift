import SwiftUI

/// Geist-style card container: neutral surface, hairline border, restrained radius, and subtle depth.
struct GlassCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(BrutalTheme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 2, x: 0, y: 2)
    }
}

/// Accent-tinted card for alerts, active states, and callouts.
struct TintedGlassCard<Content: View>: View {
    private let tint: Color
    private let content: Content

    init(tint: Color = BrutalTheme.accent, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(BrutalTheme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .fill(tint.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .stroke(tint.opacity(0.35), lineWidth: BrutalTheme.borderWidth)
            )
    }
}
