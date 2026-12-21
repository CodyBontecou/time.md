import Foundation
#if canImport(AppKit)
import AppKit
#endif

struct AppBlockCandidate: Codable, Hashable, Sendable {
    var identifier: String
    var displayName: String?
    var processIdentifier: Int32?

    nonisolated init(identifier: String, displayName: String? = nil, processIdentifier: Int32? = nil) {
        self.identifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.processIdentifier = processIdentifier
    }
}

enum AppBlockEnforcementAction: String, Codable, CaseIterable, Sendable {
    /// Safest default: explain the block, hide the blocked app, then bring
    /// time.md forward so the user can see the countdown and adjust rules.
    case showCountdownAndHide
    /// Hide the app without foregrounding time.md.
    case hide
    /// Request graceful termination. This can fail and should remain opt-in.
    case terminate
    /// Explain only; useful for dry-runs and accessibility fallback.
    case notifyOnly
}

enum AppBlockMatchKind: String, Codable, Sendable {
    case app
    case category
}

struct AppBlockMatch: Hashable, Sendable {
    var kind: AppBlockMatchKind
    var target: BlockTarget
    var activeBlock: ActiveBlock
    var category: String?
}

struct AppBlockEnforcementResult: Hashable, Sendable {
    var app: AppBlockCandidate
    var match: AppBlockMatch
    var action: AppBlockEnforcementAction
    var enforcedAt: Date
    var blockedUntil: Date
    var didPerformAction: Bool
    var wasThrottled: Bool
    var errorDescription: String?
}

nonisolated protocol AppBlockControlling: Sendable {
    func hide(_ app: AppBlockCandidate) async throws -> Bool
    func terminate(_ app: AppBlockCandidate) async throws -> Bool
    func activateBlockerApp() async
}

nonisolated protocol AppBlockNoticePresenting: Sendable {
    func showBlockNotice(for app: AppBlockCandidate, match: AppBlockMatch, until blockedUntil: Date, action: AppBlockEnforcementAction) async
}

struct AppBlockCategoryResolver: Sendable {
    var categoryForApp: @Sendable (String) -> String?
    var fallbackCategoryForApp: @Sendable (String) -> String?

    nonisolated init(
        categoryForApp: @escaping @Sendable (String) -> String?,
        fallbackCategoryForApp: @escaping @Sendable (String) -> String? = { _ in nil }
    ) {
        self.categoryForApp = categoryForApp
        self.fallbackCategoryForApp = fallbackCategoryForApp
    }

    static var live: AppBlockCategoryResolver {
        AppBlockCategoryResolver(
            categoryForApp: { identifier in try? CategoryMappingStore.category(for: identifier) },
            fallbackCategoryForApp: { identifier in
                #if canImport(AppKit)
                return AppCategorizer.resolveCategory(for: identifier)
                #else
                return nil
                #endif
            }
        )
    }

    func category(for app: AppBlockCandidate) -> String? {
        let identifier = app.identifier
        return categoryForApp(identifier)
            ?? app.displayName.flatMap(categoryForApp)
            ?? fallbackCategoryForApp(identifier)
            ?? app.displayName.flatMap(fallbackCategoryForApp)
    }
}

struct NoopAppBlockController: AppBlockControlling {
    nonisolated init() {}
    func hide(_ app: AppBlockCandidate) async throws -> Bool { true }
    func terminate(_ app: AppBlockCandidate) async throws -> Bool { true }
    func activateBlockerApp() async {}
}

struct NoopAppBlockNoticePresenter: AppBlockNoticePresenting {
    nonisolated init() {}
    func showBlockNotice(for app: AppBlockCandidate, match: AppBlockMatch, until blockedUntil: Date, action: AppBlockEnforcementAction) async {}
}

final class AppBlockEnforcer: @unchecked Sendable {
    static let enabledKey = "appCategoryBlockEnforcementEnabled"
    static let actionKey = "appCategoryBlockEnforcementAction"
    static let allowProtectedAppsKey = "appCategoryBlockEnforcementAllowProtectedApps"

    private let engine: BlockPolicyEngine
    private let categoryResolver: AppBlockCategoryResolver
    private let controller: any AppBlockControlling
    private let presenter: any AppBlockNoticePresenting
    private let now: @Sendable () -> Date
    private let protectedAppIdentifiers: Set<String>
    private let throttleInterval: TimeInterval
    private let shouldLogAuditEvents: Bool
    private let lock = NSLock()
    private var lastActionByAppIdentifier: [String: Date] = [:]

    var action: AppBlockEnforcementAction
    var allowProtectedApps: Bool
    var enabled: Bool

    nonisolated static var liveAction: AppBlockEnforcementAction {
        if let raw = UserDefaults.standard.string(forKey: actionKey),
           let action = AppBlockEnforcementAction(rawValue: raw) {
            return action
        }
        return .showCountdownAndHide
    }

    nonisolated static var isLiveEnabled: Bool {
        if let value = UserDefaults.standard.object(forKey: enabledKey) as? Bool { return value }
        return true
    }

    nonisolated static var defaultProtectedAppIdentifiers: Set<String> {
        var identifiers: Set<String> = [
            "com.apple.finder",
            "com.apple.systempreferences",
            "com.apple.SystemSettings",
            "com.apple.Terminal",
            "com.apple.loginwindow",
            "com.apple.dock",
            "com.apple.controlcenter",
            "com.apple.ActivityMonitor"
        ]
        if let selfIdentifier = Bundle.main.bundleIdentifier {
            identifiers.insert(selfIdentifier)
        }
        return identifiers
    }

    static var live: AppBlockEnforcer {
        AppBlockEnforcer(
            engine: BlockPolicyEngine(),
            categoryResolver: .live,
            controller: LiveAppBlockController(),
            presenter: AppBlockNoticeWindowPresenter.shared,
            action: liveAction,
            allowProtectedApps: UserDefaults.standard.bool(forKey: allowProtectedAppsKey),
            enabled: isLiveEnabled,
            protectedAppIdentifiers: defaultProtectedAppIdentifiers
        )
    }

    init(
        engine: BlockPolicyEngine = BlockPolicyEngine(),
        categoryResolver: AppBlockCategoryResolver,
        controller: any AppBlockControlling = NoopAppBlockController(),
        presenter: any AppBlockNoticePresenting = NoopAppBlockNoticePresenter(),
        action: AppBlockEnforcementAction = .showCountdownAndHide,
        allowProtectedApps: Bool = false,
        enabled: Bool = true,
        protectedAppIdentifiers: Set<String> = AppBlockEnforcer.defaultProtectedAppIdentifiers,
        throttleInterval: TimeInterval = 5,
        shouldLogAuditEvents: Bool = true,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.engine = engine
        self.categoryResolver = categoryResolver
        self.controller = controller
        self.presenter = presenter
        self.action = action
        self.allowProtectedApps = allowProtectedApps
        self.enabled = enabled
        self.protectedAppIdentifiers = protectedAppIdentifiers
        self.throttleInterval = throttleInterval
        self.shouldLogAuditEvents = shouldLogAuditEvents
        self.now = now
    }

    @discardableResult
    func enforceIfNeeded(for app: AppBlockCandidate) async -> AppBlockEnforcementResult? {
        guard enabled, !app.identifier.isEmpty else { return nil }
        let currentTime = now()
        guard allowProtectedApps || !isProtected(app) else { return nil }

        do {
            _ = try engine.clearExpiredBlocks(now: currentTime)
            let activeBlocks = try engine.activeBlocks(now: currentTime)
            guard let match = try match(for: app, activeBlocks: activeBlocks) else { return nil }

            if let lastAction = lastActionDate(for: app.identifier),
               currentTime.timeIntervalSince(lastAction) < throttleInterval {
                return AppBlockEnforcementResult(
                    app: app,
                    match: match,
                    action: action,
                    enforcedAt: currentTime,
                    blockedUntil: match.activeBlock.effectiveBlockedUntil,
                    didPerformAction: false,
                    wasThrottled: true,
                    errorDescription: nil
                )
            }

            await presenter.showBlockNotice(for: app, match: match, until: match.activeBlock.effectiveBlockedUntil, action: action)

            var didPerformAction = false
            var errorDescription: String?
            do {
                didPerformAction = try await performConfiguredAction(action, for: app)
            } catch {
                errorDescription = error.localizedDescription
            }

            setLastActionDate(currentTime, for: app.identifier)
            let result = AppBlockEnforcementResult(
                app: app,
                match: match,
                action: action,
                enforcedAt: currentTime,
                blockedUntil: match.activeBlock.effectiveBlockedUntil,
                didPerformAction: didPerformAction,
                wasThrottled: false,
                errorDescription: errorDescription
            )
            if shouldLogAuditEvents {
                try? logAuditEvent(result)
            }
            return result
        } catch {
            NSLog("[AppBlockEnforcer] Failed to evaluate app block for \(app.identifier): \(error.localizedDescription)")
            return nil
        }
    }

    private func lastActionDate(for identifier: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return lastActionByAppIdentifier[identifier]
    }

    private func setLastActionDate(_ date: Date, for identifier: String) {
        lock.lock()
        defer { lock.unlock() }
        lastActionByAppIdentifier[identifier] = date
    }

    private func match(for app: AppBlockCandidate, activeBlocks: [ActiveBlock]) throws -> AppBlockMatch? {
        let appTarget = try BlockTarget.app(app.identifier)
        let category = categoryResolver.category(for: app)
        let categoryTarget = try category.flatMap { try BlockTarget.category($0) }

        let appMatch = activeBlocks.first { block in
            guard block.state.target.type == .app else { return false }
            guard block.rule?.enforcementMode != .monitorOnly else { return false }
            return block.state.target == appTarget || block.state.target.value == app.identifier
        }
        if let appMatch {
            return AppBlockMatch(kind: .app, target: appTarget, activeBlock: appMatch, category: category)
        }

        if let categoryTarget {
            let categoryMatch = activeBlocks.first { block in
                guard block.state.target.type == .category else { return false }
                guard block.rule?.enforcementMode != .monitorOnly else { return false }
                return block.state.target == categoryTarget
            }
            if let categoryMatch {
                return AppBlockMatch(kind: .category, target: categoryTarget, activeBlock: categoryMatch, category: category)
            }
        }
        return nil
    }

    private func performConfiguredAction(_ action: AppBlockEnforcementAction, for app: AppBlockCandidate) async throws -> Bool {
        switch action {
        case .showCountdownAndHide:
            let didHide = try await controller.hide(app)
            await controller.activateBlockerApp()
            return didHide
        case .hide:
            return try await controller.hide(app)
        case .terminate:
            return try await controller.terminate(app)
        case .notifyOnly:
            return true
        }
    }

    private func isProtected(_ app: AppBlockCandidate) -> Bool {
        let candidates = [app.identifier, app.displayName].compactMap { $0 }
        return candidates.contains { protectedAppIdentifiers.contains($0) }
    }

    private func logAuditEvent(_ result: AppBlockEnforcementResult) throws {
        try BlockRuleStore.appendAuditEvent(BlockAuditEvent(
            timestamp: result.enforcedAt,
            kind: .blockDenied,
            target: result.match.target,
            ruleID: result.match.activeBlock.state.ruleID,
            message: "App block enforcement applied",
            metadata: [
                "appIdentifier": result.app.identifier,
                "appDisplayName": result.app.displayName ?? "",
                "matchKind": result.match.kind.rawValue,
                "category": result.match.category ?? "",
                "action": result.action.rawValue,
                "didPerformAction": String(result.didPerformAction),
                "blockedUntil": String(result.blockedUntil.timeIntervalSince1970),
                "error": result.errorDescription ?? ""
            ]
        ))
    }
}

#if canImport(AppKit)
struct LiveAppBlockController: AppBlockControlling {
    nonisolated init() {}

    func hide(_ app: AppBlockCandidate) async throws -> Bool {
        await MainActor.run {
            runningApplication(for: app)?.hide() ?? false
        }
    }

    func terminate(_ app: AppBlockCandidate) async throws -> Bool {
        await MainActor.run {
            runningApplication(for: app)?.terminate() ?? false
        }
    }

    func activateBlockerApp() async {
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @MainActor
    private func runningApplication(for app: AppBlockCandidate) -> NSRunningApplication? {
        if let pid = app.processIdentifier {
            return NSRunningApplication(processIdentifier: pid)
        }
        return NSWorkspace.shared.runningApplications.first { running in
            running.bundleIdentifier == app.identifier || running.localizedName == app.identifier
        }
    }
}

final class AppBlockNoticeWindowPresenter: AppBlockNoticePresenting, @unchecked Sendable {
    static let shared = AppBlockNoticeWindowPresenter()

    private init() {}

    func showBlockNotice(for app: AppBlockCandidate, match: AppBlockMatch, until blockedUntil: Date, action: AppBlockEnforcementAction) async {
        await MainActor.run {
            AppBlockNoticeWindowController.shared.show(app: app, match: match, blockedUntil: blockedUntil, action: action)
        }
    }
}

@MainActor
final class AppBlockNoticeWindowController {
    static let shared = AppBlockNoticeWindowController()

    private var window: NSWindow?
    private var timer: Timer?
    private let messageLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var blockedUntil = Date()
    private var appName = "App"
    private var category: String?

    private init() {}

    func show(app: AppBlockCandidate, match: AppBlockMatch, blockedUntil: Date, action: AppBlockEnforcementAction) {
        self.blockedUntil = blockedUntil
        self.appName = app.displayName?.isEmpty == false ? app.displayName! : app.identifier
        self.category = match.category

        if window == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 220),
                styleMask: [.titled, .closable, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "Blocked by time.md"
            panel.level = .floating
            panel.center()

            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
            stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
            stack.translatesAutoresizingMaskIntoConstraints = false

            messageLabel.font = .systemFont(ofSize: 20, weight: .semibold)
            messageLabel.lineBreakMode = .byWordWrapping
            messageLabel.maximumNumberOfLines = 2
            detailLabel.font = .systemFont(ofSize: 14)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.lineBreakMode = .byWordWrapping
            detailLabel.maximumNumberOfLines = 5

            stack.addArrangedSubview(messageLabel)
            stack.addArrangedSubview(detailLabel)
            panel.contentView = stack
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
                stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
                stack.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor)
            ])
            window = panel
        }

        updateLabels(action: action)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        timer?.invalidate()
        guard !BlockState.isManualBlock(until: blockedUntil) else {
            timer = nil
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if Date() >= self.blockedUntil {
                    self.close()
                } else {
                    self.updateLabels(action: action)
                }
            }
        }
        timer?.tolerance = 0.25
    }

    private func updateLabels(action: AppBlockEnforcementAction) {
        let actionText: String
        switch action {
        case .showCountdownAndHide, .hide:
            actionText = "time.md hid the app so you can switch to something else."
        case .terminate:
            actionText = "time.md requested the app to quit."
        case .notifyOnly:
            actionText = "time.md is only showing this reminder."
        }

        if BlockState.isManualBlock(until: blockedUntil) {
            messageLabel.stringValue = "\(appName) is blocked"
            let scope = category.map { " because its \($0) category block is on" } ?? " because its block is on"
            detailLabel.stringValue = "You opened \(appName)\(scope). Turn the block off in time.md to use it again. \(actionText)"
            return
        }

        let remaining = max(0, Int(ceil(blockedUntil.timeIntervalSince(Date()))))
        let minutes = remaining / 60
        let seconds = remaining % 60
        let countdown = minutes > 0 ? "\(minutes)m \(seconds)s" : "\(seconds)s"
        messageLabel.stringValue = "\(appName) is blocked for \(countdown)"
        let scope = category.map { " because its \($0) category is cooling down" } ?? " because it is cooling down"
        detailLabel.stringValue = "You opened \(appName)\(scope). It will become available at \(blockedUntil.formatted(date: .omitted, time: .shortened)). \(actionText)"
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
    }
}

final class AppBlockActivationWatcher: @unchecked Sendable {
    static let shared = AppBlockActivationWatcher()

    private let enforcer: AppBlockEnforcer
    private var observer: NSObjectProtocol?

    init(enforcer: AppBlockEnforcer = .live) {
        self.enforcer = enforcer
    }

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.enforce(running)
        }
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            enforce(frontmost)
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
    }

    private func enforce(_ running: NSRunningApplication) {
        let identifier = running.bundleIdentifier ?? running.localizedName ?? ""
        let app = AppBlockCandidate(
            identifier: identifier,
            displayName: running.localizedName,
            processIdentifier: running.processIdentifier
        )
        Task { _ = await enforcer.enforceIfNeeded(for: app) }
    }
}

struct BrowserPathBlockContext: Hashable, Sendable {
    enum ScriptKind: Sendable {
        case safari
        case chromium
    }

    var appName: String
    var bundleIdentifier: String
    var processIdentifier: Int32
    var scriptKind: ScriptKind
}

struct BrowserPathBlockEnforcementResult: Hashable, Sendable {
    var context: BrowserPathBlockContext
    var matchedTarget: BlockTarget
    var activeBlock: ActiveBlock
    var currentURL: String
    var redirectedAt: Date
    var didRedirect: Bool
    var errorDescription: String?
}

protocol BrowserURLControlling: Sendable {
    func frontmostSupportedBrowser() async -> BrowserPathBlockContext?
    func currentURL(in context: BrowserPathBlockContext) async throws -> String?
    func setURL(_ url: String, in context: BrowserPathBlockContext) async throws
}

struct LiveBrowserURLController: BrowserURLControlling {
    nonisolated init() {}

    func frontmostSupportedBrowser() async -> BrowserPathBlockContext? {
        await MainActor.run {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  let context = Self.context(for: app) else { return nil }
            return context
        }
    }

    func currentURL(in context: BrowserPathBlockContext) async throws -> String? {
        let script: String
        switch context.scriptKind {
        case .safari:
            script = """
            tell application \"\(context.appName)\"
                if (count of documents) = 0 then return \"\"
                return URL of front document
            end tell
            """
        case .chromium:
            script = """
            tell application \"\(context.appName)\"
                if (count of windows) = 0 then return \"\"
                return URL of active tab of front window
            end tell
            """
        }
        let output = try await Self.runAppleScript(script)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func setURL(_ url: String, in context: BrowserPathBlockContext) async throws {
        let escapedURL = Self.appleScriptString(url)
        let script: String
        switch context.scriptKind {
        case .safari:
            script = """
            tell application \"\(context.appName)\"
                if (count of documents) = 0 then return
                set URL of front document to \"\(escapedURL)\"
            end tell
            """
        case .chromium:
            script = """
            tell application \"\(context.appName)\"
                if (count of windows) = 0 then return
                set URL of active tab of front window to \"\(escapedURL)\"
            end tell
            """
        }
        _ = try await Self.runAppleScript(script)
    }

    private static func context(for app: NSRunningApplication) -> BrowserPathBlockContext? {
        let bundleID = app.bundleIdentifier ?? ""
        let localizedName = app.localizedName ?? ""
        let appName: String
        let kind: BrowserPathBlockContext.ScriptKind

        switch bundleID {
        case "com.apple.Safari":
            appName = "Safari"
            kind = .safari
        case "com.google.Chrome":
            appName = "Google Chrome"
            kind = .chromium
        case "company.thebrowser.Browser":
            appName = "Arc"
            kind = .chromium
        case "com.brave.Browser":
            appName = "Brave Browser"
            kind = .chromium
        case "com.microsoft.edgemac":
            appName = "Microsoft Edge"
            kind = .chromium
        default:
            switch localizedName {
            case "Safari":
                appName = "Safari"
                kind = .safari
            case "Google Chrome", "Arc", "Brave Browser", "Microsoft Edge":
                appName = localizedName
                kind = .chromium
            default:
                return nil
            }
        }

        return BrowserPathBlockContext(
            appName: appName,
            bundleIdentifier: bundleID.isEmpty ? localizedName : bundleID,
            processIdentifier: app.processIdentifier,
            scriptKind: kind
        )
    }

    private static func appleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runAppleScript(_ script: String) async throws -> String {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]

            let output = Pipe()
            let error = Pipe()
            process.standardOutput = output
            process.standardError = error

            try process.run()
            process.waitUntilExit()

            let outputData = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = error.fileHandleForReading.readDataToEndOfFile()
            let outputString = String(data: outputData, encoding: .utf8) ?? ""
            let errorString = String(data: errorData, encoding: .utf8) ?? ""

            guard process.terminationStatus == 0 else {
                throw NSError(
                    domain: "BrowserPathBlockEnforcer",
                    code: Int(process.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: errorString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AppleScript failed." : errorString.trimmingCharacters(in: .whitespacesAndNewlines)]
                )
            }
            return outputString
        }.value
    }
}

final class BrowserPathBlockEnforcer: @unchecked Sendable {
    private let engine: BlockPolicyEngine
    private let controller: any BrowserURLControlling
    private let now: @Sendable () -> Date
    private let throttleInterval: TimeInterval
    private let lock = NSLock()
    private var lastRedirectByKey: [String: Date] = [:]

    init(
        engine: BlockPolicyEngine = BlockPolicyEngine(),
        controller: any BrowserURLControlling = LiveBrowserURLController(),
        now: @escaping @Sendable () -> Date = { Date() },
        throttleInterval: TimeInterval = 3
    ) {
        self.engine = engine
        self.controller = controller
        self.now = now
        self.throttleInterval = throttleInterval
    }

    @discardableResult
    func enforceFrontmostBrowserIfNeeded() async -> BrowserPathBlockEnforcementResult? {
        let currentTime = now()
        do {
            _ = try engine.clearExpiredBlocks(now: currentTime)
            let activePathBlocks = try engine.activeBlocks(now: currentTime).filter { block in
                guard block.state.target.type == .domain,
                      block.state.target.isWebsitePathTarget else { return false }
                if let rule = block.rule, (!rule.enabled || rule.enforcementMode != .domainNetwork) { return false }
                return true
            }
            guard !activePathBlocks.isEmpty,
                  let context = await controller.frontmostSupportedBrowser(),
                  let currentURL = try await controller.currentURL(in: context),
                  let matchedBlock = Self.match(currentURL: currentURL, activePathBlocks: activePathBlocks) else { return nil }

            let redirectKey = "\(context.bundleIdentifier)|\(matchedBlock.state.target.value)|\(currentURL)"
            guard shouldRedirect(key: redirectKey, now: currentTime) else {
                return BrowserPathBlockEnforcementResult(
                    context: context,
                    matchedTarget: matchedBlock.state.target,
                    activeBlock: matchedBlock,
                    currentURL: currentURL,
                    redirectedAt: currentTime,
                    didRedirect: false,
                    errorDescription: nil
                )
            }

            let blockedURL = Self.blockedDataURL(target: matchedBlock.state.target, blockedUntil: matchedBlock.effectiveBlockedUntil)
            var didRedirect = false
            var errorDescription: String?
            do {
                try await controller.setURL(blockedURL, in: context)
                didRedirect = true
            } catch {
                errorDescription = error.localizedDescription
            }
            setLastRedirectDate(currentTime, for: redirectKey)

            let result = BrowserPathBlockEnforcementResult(
                context: context,
                matchedTarget: matchedBlock.state.target,
                activeBlock: matchedBlock,
                currentURL: currentURL,
                redirectedAt: currentTime,
                didRedirect: didRedirect,
                errorDescription: errorDescription
            )
            try? logAuditEvent(result)
            return result
        } catch {
            NSLog("[BrowserPathBlockEnforcer] Failed to evaluate browser path block: \(error.localizedDescription)")
            return nil
        }
    }

    nonisolated static func match(currentURL: String, activePathBlocks: [ActiveBlock]) -> ActiveBlock? {
        guard let url = URLComponents(string: currentURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let candidates = try? BlockTarget.domainCandidateTargets(for: currentURL) else { return nil }
        let candidateSet = Set(candidates)
        return activePathBlocks.first { candidateSet.contains($0.state.target) }
    }

    private func shouldRedirect(key: String, now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastRedirectByKey[key], now.timeIntervalSince(last) < throttleInterval {
            return false
        }
        return true
    }

    private func setLastRedirectDate(_ date: Date, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        lastRedirectByKey[key] = date
    }

    private func logAuditEvent(_ result: BrowserPathBlockEnforcementResult) throws {
        try BlockRuleStore.appendAuditEvent(BlockAuditEvent(
            timestamp: result.redirectedAt,
            kind: .blockDenied,
            target: result.matchedTarget,
            ruleID: result.activeBlock.state.ruleID,
            message: "Browser path block enforcement applied",
            metadata: [
                "browser": result.context.appName,
                "currentURL": result.currentURL,
                "didRedirect": String(result.didRedirect),
                "blockedUntil": String(result.activeBlock.effectiveBlockedUntil.timeIntervalSince1970),
                "error": result.errorDescription ?? ""
            ]
        ))
    }

    nonisolated private static func blockedDataURL(target: BlockTarget, blockedUntil: Date) -> String {
        let subtitle: String
        if BlockState.isManualBlock(until: blockedUntil) {
            subtitle = "This website path is blocked until you turn it off in time.md."
        } else {
            subtitle = "This website path is blocked until \(blockedUntil.formatted(date: .omitted, time: .shortened))."
        }
        let html = """
        <!doctype html><html><head><meta charset=\"utf-8\"><title>Blocked by time.md</title><style>body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#111;color:#f4f4f5;display:grid;place-items:center;min-height:100vh;margin:0}.card{max-width:640px;padding:40px;border:1px solid #3f3f46;border-radius:20px;background:#18181b}h1{font-size:32px;margin:0 0 12px}p{color:#a1a1aa;font-size:17px;line-height:1.45}.target{color:#a78bfa;font-family:ui-monospace,SFMono-Regular,monospace}</style></head><body><main class=\"card\"><h1>Blocked by time.md</h1><p><span class=\"target\">\(escapeHTML(target.value))</span></p><p>\(escapeHTML(subtitle))</p></main></body></html>
        """
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return "data:text/html;charset=utf-8," + (html.addingPercentEncoding(withAllowedCharacters: allowed) ?? "Blocked%20by%20time.md")
    }

    nonisolated private static func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

final class BrowserPathBlockActivationWatcher: @unchecked Sendable {
    static let shared = BrowserPathBlockActivationWatcher()

    private let enforcer: BrowserPathBlockEnforcer
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var isChecking = false

    init(enforcer: BrowserPathBlockEnforcer = BrowserPathBlockEnforcer()) {
        self.enforcer = enforcer
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.checkOnce()
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
        isChecking = false
    }

    private func checkOnce() {
        lock.lock()
        guard !isChecking else {
            lock.unlock()
            return
        }
        isChecking = true
        lock.unlock()

        Task { [weak self] in
            guard let self else { return }
            _ = await enforcer.enforceFrontmostBrowserIfNeeded()
            lock.lock()
            isChecking = false
            lock.unlock()
        }
    }
}
#endif
