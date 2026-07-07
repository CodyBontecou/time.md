import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - macOS Onboarding Flow

/// First-launch onboarding for macOS — explains features, data flow, and limitations.
struct MacOnboardingView: View {
    static let completionStorageKey = "hasCompletedMacOnboardingWithTrialPaywall"

    @Environment(LicenseActivationStore.self) private var activationStore
    @Binding var isPresented: Bool
    var onStartDemo: () -> Void = {}
    @State private var currentPage = 0
    @State private var animateIn = false
    @State private var isInstallingDomainHelper = false
    @State private var domainHelperStatus: String?

    private var paywallPageIndex: Int { pages.count }
    private var totalSlides: Int { pages.count + 1 }
    private var isOnLastInfoSlide: Bool { currentPage == pages.count - 1 }
    private var isOnPaywallSlide: Bool { currentPage == paywallPageIndex }

    private static let allPages: [MacOnboardingPage] = [
        MacOnboardingPage(
            icon: "clock.badge.checkmark.fill",
            iconColor: BrutalTheme.accent,
            tag: "01 / WELCOME",
            title: "time.md",
            subtitle: "Privacy-first screen time analytics for macOS.\nUnderstand your digital habits without compromising your data.",
            features: [],
            screenshot: "OnboardingOverview",
            alignsHeaderWithScreenshotSlides: true,
            usesAppIcon: true
        ),
        MacOnboardingPage(
            icon: "chart.pie.fill",
            iconColor: BrutalTheme.accent,
            tag: "02 / OVERVIEW",
            title: "Your day at a glance",
            subtitle: "Total time, daily averages, peak hour, top apps, and activity heatmaps — all on one screen.",
            features: [],
            screenshot: "OnboardingOverview"
        ),
        MacOnboardingPage(
            icon: "list.bullet.rectangle",
            iconColor: BrutalTheme.accent,
            tag: "03 / DETAILS",
            title: "Every session, every switch",
            subtitle: "Inspect individual sessions, top app transitions, app filters, and peak context-switching hours.",
            features: [],
            screenshot: "OnboardingDetails"
        ),
        MacOnboardingPage(
            icon: "folder.fill",
            iconColor: BrutalTheme.accent,
            tag: "04 / PROJECTS",
            title: "Roll apps into projects",
            subtitle: "Group apps into categories like Productivity, Communication, or Design — and see how your time splits.",
            features: [],
            screenshot: "OnboardingProjects"
        ),
        MacOnboardingPage(
            icon: "wand.and.stars",
            iconColor: BrutalTheme.accent,
            tag: "05 / RULES",
            title: "Keep categories clean",
            subtitle: "Map every app once with built-in suggestions. Coverage tracking shows what's still uncategorized.",
            features: [],
            screenshot: "OnboardingRules"
        ),
        MacOnboardingPage(
            icon: "shield.lefthalf.filled.badge.checkmark",
            iconColor: BrutalTheme.accent,
            tag: "06 / BLOCKING",
            title: "Block distractions when you need focus",
            subtitle: "Create simple on/off website and app blocks, run diagnostics, and turn everything off from one place.",
            features: [],
            screenshot: "OnboardingBlocking"
        ),
        MacOnboardingPage(
            icon: "globe",
            iconColor: BrutalTheme.accent,
            tag: "07 / WEB HISTORY",
            title: "Where you spend time online",
            subtitle: "Top domains, visit timelines, daily averages, and peak browsing hours across local browser history.",
            features: [],
            screenshot: "OnboardingWebHistory"
        ),
        MacOnboardingPage(
            icon: "dot.radiowaves.left.and.right",
            iconColor: BrutalTheme.accent,
            tag: "08 / HERDR",
            title: "Bring workspace activity into the timeline",
            subtitle: "Import Herdr telemetry when enabled, then review focus sessions and workspace context beside screen time.",
            features: [],
            screenshot: "OnboardingHerdr"
        ),
        MacOnboardingPage(
            icon: "chart.line.uptrend.xyaxis",
            iconColor: BrutalTheme.accent,
            tag: "09 / REPORTS",
            title: "Trends & weekday patterns",
            subtitle: "Summarize any range with distribution charts, weekday averages, category tables, and quick exports.",
            features: [],
            screenshot: "OnboardingReports"
        ),
        MacOnboardingPage(
            icon: "square.and.arrow.up.fill",
            iconColor: BrutalTheme.accent,
            tag: "10 / EXPORT",
            title: "Your data, your format",
            subtitle: "Pick exactly which sections, filters, date ranges, and formats to export. CSV, JSON, YAML, Markdown, or Obsidian.",
            features: [],
            screenshot: "OnboardingExport"
        ),
        MacOnboardingPage(
            icon: "gearshape.fill",
            iconColor: BrutalTheme.accent,
            tag: "11 / SETTINGS",
            title: "Make time.md fit your workflow",
            subtitle: "Choose themes, visibility, browser sources, CLI integration, auto-export behavior, and local privacy controls.",
            features: [],
            screenshot: "OnboardingSettings"
        ),
        MacOnboardingPage(
            icon: "lock.shield.fill",
            iconColor: BrutalTheme.accent,
            tag: "12 / PRIVACY",
            title: "Local-first, by design",
            subtitle: "time.md tracks app switches in real time while keeping activity data on your Mac.",
            features: [
                MacOnboardingFeature(icon: "bolt.fill", text: "Real-time tracking uses local macOS workspace events"),
                MacOnboardingFeature(icon: "lock.fill", text: "Screen time, browser history, and exports stay on-device"),
                MacOnboardingFeature(icon: "person.slash", text: "No app account or sign-up required"),
                MacOnboardingFeature(icon: "key.fill", text: "Trial and license checks verify entitlement — not activity"),
            ],
            alignsHeaderWithScreenshotSlides: true
        ),
        MacOnboardingPage(
            icon: "shield.lefthalf.filled.badge.checkmark",
            iconColor: BrutalTheme.accent,
            tag: "13 / OPTIONAL",
            title: "Optional one-time blocking setup",
            subtitle: "Install a tiny macOS helper once so website blocks can update /etc/hosts and pf without asking for your password every time a domain changes.",
            features: [
                MacOnboardingFeature(icon: "lock.open.fill", text: "macOS asks for your password only during setup or helper upgrades"),
                MacOnboardingFeature(icon: "list.bullet.rectangle", text: "time.md only manages its marked hosts block and pf anchor"),
                MacOnboardingFeature(icon: "arrow.triangle.2.circlepath", text: "Future rule changes are applied automatically by the helper"),
            ],
            alignsHeaderWithScreenshotSlides: true,
            showsDomainHelperSetup: true
        ),
    ]

    private var pages: [MacOnboardingPage] {
        Self.allPages
            .filter { FeatureFlags.default.enableHerdrIntegration || $0.screenshot != "OnboardingHerdr" }
            .enumerated()
            .map { index, page in
                var page = page
                let label = page.tag
                    .split(separator: "/", maxSplits: 1)
                    .last
                    .map { String($0).trimmingCharacters(in: .whitespaces) } ?? page.tag
                let number = index + 1
                page.tag = "\(number < 10 ? "0" : "")\(number) / \(label)"
                return page
            }
    }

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
            Group {
                if isOnPaywallSlide {
                    MacOnboardingPaywallView(onStartDemo: onStartDemo)
                } else {
                    MacOnboardingPageView(page: pages[currentPage], isActive: true)
                }
            }
            .id(currentPage)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(x: 20)),
                removal: .opacity.combined(with: .offset(x: -20))
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isOnPaywallSlide && pages[currentPage].showsDomainHelperSetup {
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
                    if isOnPaywallSlide {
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
                        Image(systemName: isOnPaywallSlide ? "arrow.right" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(isOnPaywallSlide && !activationStore.isUnlockedForLaunch ? BrutalTheme.textTertiary : .white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: BrutalTheme.pillCornerRadius)
                            .fill(isOnPaywallSlide && !activationStore.isUnlockedForLaunch ? Color.primary.opacity(0.08) : Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(isOnPaywallSlide && !activationStore.isUnlockedForLaunch)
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
        .overlay(alignment: .topLeading) {
            MacOnboardingBrandMark()
                .padding(.leading, 32)
                .padding(.top, 26)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.5)) {
                animateIn = true
            }
        }
    }

    private var continueLabel: String {
        if isOnPaywallSlide {
            if activationStore.phase == .checking { return "Checking…" }
            return activationStore.isUnlockedForLaunch ? "Enter time.md" : "Unlock to Continue"
        }
        return isOnLastInfoSlide ? "Continue to Trial" : "Continue"
    }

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
        UserDefaults.standard.set(true, forKey: Self.completionStorageKey)
        withAnimation(.easeInOut(duration: 0.25)) {
            isPresented = false
        }
    }
}

// MARK: - Page View

private struct MacOnboardingPageView: View {
    let page: MacOnboardingPage
    let isActive: Bool

    private var usesScreenshotHeaderLayout: Bool {
        page.screenshot != nil || page.alignsHeaderWithScreenshotSlides
    }

    var body: some View {
        VStack(spacing: 0) {
            if !usesScreenshotHeaderLayout {
                Spacer(minLength: 0)
            }

            // Tag line
            Text(LocalizedStringKey(page.tag))
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(2)
                .padding(.bottom, 14)

            // Icon — hidden on screenshot-style slides; the lower content is the visual.
            if page.screenshot == nil && !page.alignsHeaderWithScreenshotSlides {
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
                .font(.system(size: usesScreenshotHeaderLayout ? 28 : 32, weight: .black, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
                .padding(.bottom, 8)

            // Subtitle
            Text(LocalizedStringKey(page.subtitle))
                .font(.system(size: usesScreenshotHeaderLayout ? 16 : 15, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(5)
                .frame(maxWidth: usesScreenshotHeaderLayout ? 560 : 500)
                .padding(.bottom, usesScreenshotHeaderLayout ? 16 : 24)

            // Screenshot — shown directly without extra window chrome or border.
            if let screenshot = page.screenshot {
                ScreenshotCard(imageName: screenshot)
                    .frame(maxWidth: 980, maxHeight: 560)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Feature list
            if !page.features.isEmpty {
                MacOnboardingFeatureList(page: page)
                    .frame(maxWidth: 560)
                    .padding(.top, page.alignsHeaderWithScreenshotSlides ? 34 : 2)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
    }
}

// MARK: - Trial / License Slide

private struct MacOnboardingPaywallView: View {
    @Environment(LicenseActivationStore.self) private var activationStore
    @Environment(\.colorScheme) private var colorScheme
    let onStartDemo: () -> Void
    @State private var activationKey = ""

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    header

                    VStack(alignment: .leading, spacing: 14) {
                        if activationStore.phase == .checking {
                            checkingState
                        } else {
                            trialCTA
                            demoCTA
                            licenseKeySection
                        }

                        statusView
                        privacyNotes
                    }
                    .frame(maxWidth: 600, alignment: .leading)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 0)
                .frame(maxWidth: .infinity)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollIndicators(.never)
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Text("14 / TRIAL OR LICENSE")
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(2)
                .padding(.bottom, 14)

            Text("Start or activate time.md")
                .font(.system(size: 28, weight: .black, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
                .padding(.bottom, 8)

            Text("Use Stripe Checkout for a 14-day trial, or paste an existing trial/license key.")
                .font(.system(size: 16, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(5)
                .frame(maxWidth: 560)
                .padding(.bottom, 16)
        }
    }

    private var checkingState: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Checking saved trial or activation…")
                .font(BrutalTheme.bodyMono)
                .foregroundColor(BrutalTheme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(panelBackground)
        .overlay(panelBorder)
    }

    private var trialCTA: some View {
        Button {
            Task { await openTrialCheckout() }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 42, height: 42)
                    if activationStore.phase == .startingTrial {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18, weight: .bold))
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(activationStore.phase == .startingTrial ? "Opening Stripe…" : "Start 14-Day Trial")
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                    Text("Checkout returns to time.md automatically when your trial is ready.")
                        .font(BrutalTheme.captionMono)
                        .opacity(0.82)
                }

                Spacer(minLength: 0)

                Text("Card required")
                    .font(BrutalTheme.captionMono)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.16))
                    )
            }
            .foregroundColor(.white)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
                    .fill(Color.accentColor)
            )
        }
        .buttonStyle(.plain)
        .disabled(activationStore.phase.isBusy)
    }

    private var demoCTA: some View {
        Button {
            onStartDemo()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(demoIconBackground)
                        .frame(width: 42, height: 42)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(demoIconForeground)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Explore Demo Data")
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text("Click through the real app with realistic sample activity. No permissions or license required.")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                Spacer(minLength: 0)

                Text("Safe preview")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(demoBadgeForeground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(demoBadgeBackground)
                    )
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(panelBackground)
            .overlay(panelBorder)
        }
        .buttonStyle(.plain)
        .disabled(activationStore.phase.isBusy)
    }

    private var demoIconBackground: Color {
        colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.92)
    }

    private var demoIconForeground: Color {
        Color.black
    }

    private var demoBadgeForeground: Color {
        colorScheme == .light ? Color.black : Color.white
    }

    private var demoBadgeBackground: Color {
        colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.12)
    }

    private var licenseKeySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Already have a key?")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text("Paste a trial token or paid license key below.")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                Spacer(minLength: 0)

                Button("Buy License") {
                    openPurchasePortal()
                }
                .buttonStyle(.bordered)
            }

            TextField("TMDTRIAL-… or TMD-XXXX-XXXX-XXXX-XXXX-XXXX", text: $activationKey)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .disabled(activationStore.phase.isBusy)
                .onSubmit {
                    Task { await submitActivation() }
                }

            HStack(spacing: 10) {
                Button {
                    Task { await submitActivation() }
                } label: {
                    HStack(spacing: 8) {
                        if activationStore.phase == .activating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                        }
                        Text(activationStore.phase.isBusy ? "Activating…" : "Activate Key")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(activationStore.phase.isBusy || activationKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Paste Key") {
                    pasteActivationKey()
                }
                .buttonStyle(.bordered)
                .disabled(activationStore.phase.isBusy)

                Spacer(minLength: 0)
            }
        }
        .padding(18)
        .background(panelBackground)
        .overlay(panelBorder)
    }

    private var privacyNotes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Stripe handles card setup; time.md receives only entitlement records.", systemImage: "creditcard.fill")
            Label("Screen time, browser history, exports, and input-tracking data stay on this Mac.", systemImage: "lock.fill")
            Label("Paid activation unlocks permanently.", systemImage: "checkmark.seal.fill")
        }
        .font(BrutalTheme.captionMono)
        .foregroundColor(BrutalTheme.textTertiary)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 4)
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
            .fill(BrutalTheme.surface.opacity(0.62))
    }

    private var panelBorder: some View {
        RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
            .stroke(BrutalTheme.border.opacity(0.65), lineWidth: BrutalTheme.borderWidth)
    }

    @ViewBuilder
    private var statusView: some View {
        switch activationStore.phase {
        case .failed(let message):
            statusPill(message, tone: .error)
        case .activated:
            statusPill(activationStore.statusMessage ?? "Activated. Click Enter time.md to continue.", tone: .success)
        case .trialing:
            statusPill(activationStore.statusMessage ?? "Trial active — \(activationStore.trialRemainingDescription()). Click Enter time.md to continue.", tone: .success)
        case .activating:
            statusPill(activationStore.statusMessage ?? "Activating…", tone: .neutral)
        case .startingTrial:
            statusPill(activationStore.statusMessage ?? "Activating trial…", tone: .neutral)
        case .checking:
            EmptyView()
        case .needsActivation:
            if let message = activationStore.statusMessage, !message.isEmpty {
                statusPill(message, tone: .neutral)
            }
        }
    }

    private func statusPill(_ message: String, tone: StatusTone) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tone.icon)
            Text(message)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(BrutalTheme.captionMono)
        .foregroundColor(tone.foreground)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tone.background)
        )
    }

    private func submitActivation() async {
        let normalizedInput = activationKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalizedInput.hasPrefix("TMDTRIAL") {
            await activationStore.activateTrial(with: normalizedInput)
        } else {
            await activationStore.activate(with: activationKey)
        }
    }

    private func openTrialCheckout() async {
        guard let checkoutURL = await activationStore.createTrialCheckoutURL() else { return }
        #if os(macOS)
        NSWorkspace.shared.open(checkoutURL)
        #endif
    }

    private func pasteActivationKey() {
        #if os(macOS)
        if let pasted = NSPasteboard.general.string(forType: .string) {
            activationKey = LicenseActivationKeyFormatter.normalized(pasted)
        }
        #endif
    }

    private func openPurchasePortal() {
        #if os(macOS)
        NSWorkspace.shared.open(URL(string: "https://timemd.app/#portal")!)
        #endif
    }

    private enum StatusTone {
        case neutral
        case success
        case error

        var icon: String {
            switch self {
            case .neutral: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .error: return "exclamationmark.triangle.fill"
            }
        }

        var foreground: Color {
            switch self {
            case .neutral: return BrutalTheme.textSecondary
            case .success: return BrutalTheme.positive
            case .error: return BrutalTheme.danger
            }
        }

        var background: Color {
            switch self {
            case .neutral: return BrutalTheme.neutralSurface.opacity(0.72)
            case .success: return BrutalTheme.positive.opacity(0.12)
            case .error: return BrutalTheme.dangerMuted.opacity(0.82)
            }
        }
    }
}

// MARK: - Feature List

private struct MacOnboardingFeatureList: View {
    let page: MacOnboardingPage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(page.features) { feature in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: feature.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(page.iconColor)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle()
                                .fill(page.iconColor.opacity(0.14))
                        )

                    Text(LocalizedStringKey(feature.text))
                        .font(.system(size: 14, weight: .regular, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(
            RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
                .fill(BrutalTheme.surface.opacity(0.62))
        )
        .overlay(
            RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
                .stroke(BrutalTheme.border.opacity(0.65), lineWidth: BrutalTheme.borderWidth)
        )
    }
}

// MARK: - App Icon

private struct MacOnboardingBrandMark: View {
    var body: some View {
        HStack(spacing: 8) {
            MacOnboardingAppIcon(size: 24)

            Text("time.md")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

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
            .foregroundStyle(BrutalTheme.accent)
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
    var tag: String
    let title: String
    let subtitle: String
    let features: [MacOnboardingFeature]
    /// Optional asset-catalog image rendered as a window-styled mockup.
    var screenshot: String? = nil
    var alignsHeaderWithScreenshotSlides: Bool = false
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
        .environment(LicenseActivationStore.shared)
}
