import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - macOS Onboarding Flow

/// First-launch onboarding for macOS — explains features, data flow, and limitations.
struct MacOnboardingView: View {
    @Binding var isPresented: Bool
    @State private var currentPage = 0
    @State private var animateIn = false
    @State private var isInstallingDomainHelper = false
    @State private var domainHelperStatus: String?

    private var totalSlides: Int { pages.count }
    private var isOnLastInfoSlide: Bool { currentPage == pages.count - 1 }

    private let pages: [MacOnboardingPage] = [
        MacOnboardingPage(
            icon: "clock.badge.checkmark.fill",
            iconColor: .blue,
            tag: "01 / WELCOME",
            title: "time.md",
            subtitle: "Privacy-first screen time analytics for macOS.\nUnderstand your digital habits without compromising your data.",
            features: [],
            usesAppIcon: true
        ),
        MacOnboardingPage(
            icon: "chart.pie.fill",
            iconColor: .blue,
            tag: "02 / OVERVIEW",
            title: "Your day at a glance",
            subtitle: "Total time, daily averages, peak hour, top apps, and activity heatmaps — all on one screen.",
            features: [],
            screenshot: "OnboardingOverview"
        ),
        MacOnboardingPage(
            icon: "list.bullet.rectangle",
            iconColor: .blue,
            tag: "03 / DETAILS",
            title: "Every session, every switch",
            subtitle: "Inspect individual sessions, top app transitions, app filters, and peak context-switching hours.",
            features: [],
            screenshot: "OnboardingDetails"
        ),
        MacOnboardingPage(
            icon: "folder.fill",
            iconColor: .blue,
            tag: "04 / PROJECTS",
            title: "Roll apps into projects",
            subtitle: "Group apps into categories like Productivity, Communication, or Design — and see how your time splits.",
            features: [],
            screenshot: "OnboardingProjects"
        ),
        MacOnboardingPage(
            icon: "wand.and.stars",
            iconColor: .blue,
            tag: "05 / RULES",
            title: "Keep categories clean",
            subtitle: "Map every app once with built-in suggestions. Coverage tracking shows what's still uncategorized.",
            features: [],
            screenshot: "OnboardingRules"
        ),
        MacOnboardingPage(
            icon: "shield.lefthalf.filled.badge.checkmark",
            iconColor: .blue,
            tag: "06 / BLOCKING",
            title: "Block distractions when you need focus",
            subtitle: "Create simple on/off website and app blocks, run diagnostics, and turn everything off from one place.",
            features: [],
            screenshot: "OnboardingBlocking"
        ),
        MacOnboardingPage(
            icon: "globe",
            iconColor: .blue,
            tag: "07 / WEB HISTORY",
            title: "Where you spend time online",
            subtitle: "Top domains, visit timelines, daily averages, and peak browsing hours across local browser history.",
            features: [],
            screenshot: "OnboardingWebHistory"
        ),
        MacOnboardingPage(
            icon: "dot.radiowaves.left.and.right",
            iconColor: .blue,
            tag: "08 / HERDR",
            title: "Bring workspace activity into the timeline",
            subtitle: "Import Herdr telemetry when enabled, then review focus sessions and workspace context beside screen time.",
            features: [],
            screenshot: "OnboardingHerdr"
        ),
        MacOnboardingPage(
            icon: "chart.line.uptrend.xyaxis",
            iconColor: .blue,
            tag: "09 / REPORTS",
            title: "Trends & weekday patterns",
            subtitle: "Summarize any range with distribution charts, weekday averages, category tables, and quick exports.",
            features: [],
            screenshot: "OnboardingReports"
        ),
        MacOnboardingPage(
            icon: "square.and.arrow.up.fill",
            iconColor: .blue,
            tag: "10 / EXPORT",
            title: "Your data, your format",
            subtitle: "Pick exactly which sections, filters, date ranges, and formats to export. CSV, JSON, YAML, Markdown, or Obsidian.",
            features: [],
            screenshot: "OnboardingExport"
        ),
        MacOnboardingPage(
            icon: "gearshape.fill",
            iconColor: .blue,
            tag: "11 / SETTINGS",
            title: "Make time.md fit your workflow",
            subtitle: "Choose themes, visibility, browser sources, CLI/MCP integration, auto-export behavior, and local privacy controls.",
            features: [],
            screenshot: "OnboardingSettings"
        ),
        MacOnboardingPage(
            icon: "lock.shield.fill",
            iconColor: .blue,
            tag: "12 / PRIVACY",
            title: "Local-first, by design",
            subtitle: "Tracks app switches in real time. Your activity data stays on your Mac.",
            features: [
                MacOnboardingFeature(icon: "bolt.fill", text: "Real-time tracking via macOS workspace events"),
                MacOnboardingFeature(icon: "lock.fill", text: "Screen time, browser history, and exports stay local"),
                MacOnboardingFeature(icon: "person.slash", text: "No app account or sign-up required"),
                MacOnboardingFeature(icon: "key.fill", text: "Trial and license checks verify entitlement — not your activity"),
            ]
        ),
        MacOnboardingPage(
            icon: "shield.lefthalf.filled.badge.checkmark",
            iconColor: .blue,
            tag: "13 / OPTIONAL",
            title: "Optional one-time blocking setup",
            subtitle: "Install a tiny macOS helper once so website blocks can update /etc/hosts and pf without asking for your password every time a domain changes.",
            features: [
                MacOnboardingFeature(icon: "lock.open.fill", text: "macOS asks for your password only during setup or helper upgrades"),
                MacOnboardingFeature(icon: "list.bullet.rectangle", text: "time.md only manages its marked hosts block and pf anchor"),
                MacOnboardingFeature(icon: "arrow.triangle.2.circlepath", text: "Future rule changes are applied automatically by the helper"),
            ],
            showsDomainHelperSetup: true
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Navigation dots — top
            HStack(spacing: 10) {
                ForEach(0..<totalSlides, id: \.self) { index in
                    Capsule()
                        .fill(index == currentPage ? Color.accentColor : Color.primary.opacity(0.12))
                        .frame(width: index == currentPage ? 28 : 8, height: 8)
                        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: currentPage)
                }
            }
            .padding(.top, 32)
            .padding(.bottom, 12)

            // Page content
            MacOnboardingPageView(page: pages[currentPage], isActive: true)
                .id(currentPage)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 20)),
                    removal: .opacity.combined(with: .offset(x: -20))
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if pages[currentPage].showsDomainHelperSetup {
                domainHelperSetupControls
                    .padding(.horizontal, 56)
                    .padding(.bottom, 18)
            }

            HStack(spacing: 16) {
                // Back button
                if currentPage > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            currentPage -= 1
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Back")
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                        }
                        .foregroundColor(BrutalTheme.textSecondary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: BrutalTheme.pillCornerRadius)
                                .fill(Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // Continue / Get Started
                Button {
                    if isOnLastInfoSlide {
                        completeOnboarding()
                    } else {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            currentPage += 1
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(continueLabel)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        Image(systemName: !isOnLastInfoSlide ? "chevron.right" : "arrow.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: BrutalTheme.pillCornerRadius)
                            .fill(Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 32)
        }
        .frame(
            minWidth: 640,
            idealWidth: 640,
            maxWidth: .infinity,
            minHeight: 600,
            idealHeight: 600,
            maxHeight: .infinity
        )
        .background(BrutalTheme.background)
        .onAppear {
            withAnimation(.easeOut(duration: 0.5)) {
                animateIn = true
            }
        }
    }

    private var continueLabel: String { isOnLastInfoSlide ? "Continue to Trial" : "Continue" }

    private var domainHelperSetupControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button("Set up website blocking helper") {
                    installDomainHelper()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isInstallingDomainHelper)

                if isInstallingDomainHelper {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Text(domainHelperStatus ?? "You can skip this and set it up later from Blocking → Domain blocking helper.")
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func installDomainHelper() {
        isInstallingDomainHelper = true
        domainHelperStatus = "macOS will ask once to install the helper."
        Task {
            do {
                _ = try await PrivilegedDomainBlockHelperClient.shared.installOrUpgrade(withConsent: .approvedForDomainBlocking)
                domainHelperStatus = "Helper installed. Website block-list updates will be prompt-free."
            } catch {
                domainHelperStatus = error.localizedDescription
            }
            isInstallingDomainHelper = false
        }
    }

    private func completeOnboarding() {
        UserDefaults.standard.set(true, forKey: "hasCompletedMacOnboarding")
        withAnimation(.easeInOut(duration: 0.25)) {
            isPresented = false
        }
    }
}

// MARK: - Page View

private struct MacOnboardingPageView: View {
    let page: MacOnboardingPage
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            // Tag line
            Text(LocalizedStringKey(page.tag))
                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(2)
                .padding(.bottom, 14)

            // Icon — hidden on screenshot slides; the screenshot is the visual.
            if page.screenshot == nil {
                if page.usesAppIcon {
                    MacOnboardingAppIcon(size: 78)
                        .padding(.bottom, 20)
                } else {
                    Image(systemName: page.icon)
                        .font(.system(size: 48, weight: .thin))
                        .foregroundStyle(page.iconColor)
                        .padding(.bottom, 20)
                }
            }

            // Title
            Text(LocalizedStringKey(page.title))
                .font(.system(size: page.screenshot == nil ? 28 : 22, weight: .black, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
                .padding(.bottom, 8)

            // Subtitle
            Text(LocalizedStringKey(page.subtitle))
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 440)
                .padding(.bottom, page.screenshot == nil ? 24 : 18)

            // Screenshot — shown directly without extra window chrome or border.
            if let screenshot = page.screenshot {
                ScreenshotCard(imageName: screenshot)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Feature list
            if !page.features.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(page.features.enumerated()), id: \.offset) { index, feature in
                        HStack(spacing: 14) {
                            Image(systemName: feature.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(page.iconColor)
                                .frame(width: 22, alignment: .center)

                            Text(LocalizedStringKey(feature.text))
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Spacer()
                        }
                    }
                }
                .padding(.horizontal, 80)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
    }
}

// MARK: - App Icon

private struct MacOnboardingAppIcon: View {
    let size: CGFloat

    var body: some View {
        #if os(macOS)
        if let nsImage = NSImage(named: NSImage.applicationIconName) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 6)
        } else {
            fallbackIcon
        }
        #else
        fallbackIcon
        #endif
    }

    private var fallbackIcon: some View {
        Image(systemName: "clock.badge.checkmark.fill")
            .font(.system(size: size * 0.62, weight: .thin))
            .foregroundStyle(.blue)
            .frame(width: size, height: size)
    }
}

// MARK: - Screenshot Card

/// Renders an asset-catalog screenshot without any extra chrome or framing.
private struct ScreenshotCard: View {
    let imageName: String

    var body: some View {
        Image(imageName)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 10)
    }
}

// MARK: - Models

struct MacOnboardingPage {
    let icon: String
    let iconColor: Color
    let tag: String
    let title: String
    let subtitle: String
    let features: [MacOnboardingFeature]
    /// Optional asset-catalog image rendered as a window-styled mockup.
    var screenshot: String? = nil
    var showsDomainHelperSetup: Bool = false
    var usesAppIcon: Bool = false
}

struct MacOnboardingFeature: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
}

// MARK: - Preview

#Preview {
    MacOnboardingView(isPresented: .constant(true))
}
