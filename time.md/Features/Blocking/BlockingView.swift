import AppKit
import SwiftUI

struct BlockingView: View {
    @Environment(\.appEnvironment) private var appEnvironment
    @State private var viewModel = BlockingViewModel()
    @State private var newTargetType: BlockTargetType = .domain
    @State private var newTargetValue = ""
    @State private var newDisplayName = ""
    @State private var diagnosticsReport: BlockingDiagnosticsReport?
    @State private var helperSetupStatus: String?
    @State private var bulkActionStatus: String?
    @State private var pathBlockNoticeTarget: String?
    @State private var isInstallingHelper = false
    @State private var isRunningBulkAction = false
    @State private var collapsedWebsiteGroupIDs: Set<String> = []

    private let diagnosticsService = BlockingDiagnosticsService()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                addBlockCard
                blockListCard
                if shouldShowHelperCard {
                    helperStatusCard
                }
                bulkActionsCard
            }
        }
        .scrollIndicators(.never)
        .alert("Website path block added", isPresented: Binding(
            get: { pathBlockNoticeTarget != nil },
            set: { isPresented in
                if !isPresented { pathBlockNoticeTarget = nil }
            }
        )) {
            Button("OK") { pathBlockNoticeTarget = nil }
        } message: {
            Text(pathBlockNoticeMessage)
        }
        .onScreenTask(.blocking, id: appEnvironment.mode) {
            viewModel = BlockingViewModel(
                store: appEnvironment.blockingRuleStore,
                helperStatusProvider: appEnvironment.blockingHelperStatusProvider
            )
            await reloadBlockingState(reconcileDomains: appEnvironment.mode == .live)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Blocking")
                        .geistPageTitle()
                    Text("Simple on/off blocks for distracting websites and apps.")
                        .font(BrutalTheme.copyFont)
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                Spacer()
                Button {
                    Task { await reloadBlockingState(reconcileDomains: appEnvironment.mode == .live) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.danger)
                    .padding(.top, 8)
            }
        }
    }

    private var addBlockCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(BrutalTheme.sectionLabel(1, "Add A Block"))
                    .geistSectionTitle()

                Picker("Block type", selection: $newTargetType) {
                    Text("Website").tag(BlockTargetType.domain)
                    Text("App").tag(BlockTargetType.app)
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(targetPlaceholder)
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                        TextField(targetPlaceholder, text: $newTargetValue)
                            .textFieldStyle(.roundedBorder)
                    }
                    .frame(minWidth: 260)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Name (optional)")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                        TextField("Display name", text: $newDisplayName)
                            .textFieldStyle(.roundedBorder)
                    }
                    .frame(minWidth: 220)

                    Button {
                        addBlock()
                    } label: {
                        Label("Add & block", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newTargetValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .padding(.top, 18)
                }

                Text("Blocks take effect immediately. Turn the switch off when you want the website or app to be viewable again.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
    }

    private var blockListCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(BrutalTheme.sectionLabel(2, "BLOCKS"))
                        .font(BrutalTheme.headingFont)
                        .foregroundColor(BrutalTheme.textSecondary)
                        .tracking(1.5)
                    Spacer()
                    Text("On = blocked • Off = viewable")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                if blockRows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No blocks yet")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text(viewModel.emptyStateMessage)
                            .font(BrutalTheme.bodyMono)
                            .foregroundColor(BrutalTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 16)
                } else {
                    ForEach(blockListItems) { item in
                        blockListItem(item)
                    }
                }
            }
        }
    }

    private struct BlockListItem: Identifiable {
        enum Kind {
            case single(BlockingRuleRow)
            case website(WebsiteBlockGroup)
        }

        let id: String
        let sortIndex: Int
        let kind: Kind

        static func single(_ row: BlockingRuleRow, sortIndex: Int) -> BlockListItem {
            BlockListItem(id: "rule-\(row.id.uuidString)", sortIndex: sortIndex, kind: .single(row))
        }

        static func website(_ group: WebsiteBlockGroup) -> BlockListItem {
            BlockListItem(id: "website-\(group.id)", sortIndex: group.sortIndex, kind: .website(group))
        }
    }

    private struct WebsiteBlockGroup: Identifiable {
        let id: String
        let parent: BlockingRuleRow?
        let children: [BlockingRuleRow]
        let sortIndex: Int

        var title: String { parent?.targetLabel ?? id }
        var nestedCount: Int { children.count }
        var allRows: [BlockingRuleRow] {
            var rows = parent.map { [$0] } ?? []
            rows.append(contentsOf: children)
            return rows
        }
    }

    private var blockRows: [BlockingRuleRow] {
        viewModel.ruleRows.filter { row in
            row.rule.target.type == .domain || row.rule.target.type == .app
        }
    }

    private var blockListItems: [BlockListItem] {
        let rows = blockRows
        let parentHosts = Set(rows.compactMap { row -> String? in
            guard row.rule.target.type == .domain,
                  !row.rule.target.isWebsitePathTarget,
                  let host = row.rule.target.websiteHost else {
                return nil
            }
            return host
        })

        var items: [BlockListItem] = []
        var websiteBuckets: [String: [(index: Int, row: BlockingRuleRow)]] = [:]

        for (index, row) in rows.enumerated() {
            guard row.rule.target.type == .domain,
                  let groupKey = websiteGroupKey(for: row.rule.target, parentHosts: parentHosts) else {
                items.append(.single(row, sortIndex: index))
                continue
            }
            websiteBuckets[groupKey, default: []].append((index, row))
        }

        for (groupKey, entries) in websiteBuckets {
            let parentEntry = entries.first { entry in
                !entry.row.rule.target.isWebsitePathTarget && entry.row.rule.target.websiteHost == groupKey
            }
            let childEntries = entries.filter { entry in
                guard let parentEntry else { return true }
                return entry.row.id != parentEntry.row.id
            }
            let sortIndex = entries.map { $0.index }.min() ?? Int.max

            if let parentEntry, childEntries.isEmpty {
                items.append(.single(parentEntry.row, sortIndex: parentEntry.index))
                continue
            }

            if parentEntry == nil, entries.count == 1, let onlyEntry = entries.first {
                items.append(.single(onlyEntry.row, sortIndex: onlyEntry.index))
                continue
            }

            let group = WebsiteBlockGroup(
                id: groupKey,
                parent: parentEntry?.row,
                children: childEntries.sorted { $0.index < $1.index }.map { $0.row },
                sortIndex: sortIndex
            )
            items.append(.website(group))
        }

        return items.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            return lhs.id < rhs.id
        }
    }

    @ViewBuilder
    private func blockListItem(_ item: BlockListItem) -> some View {
        switch item.kind {
        case let .single(row):
            blockRow(row)
        case let .website(group):
            websiteGroup(group)
        }
    }

    private func websiteGroup(_ group: WebsiteBlockGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let parent = group.parent {
                blockRow(parent, disclosureGroupID: group.id, nestedCount: group.nestedCount)
            } else {
                websiteGroupHeader(group)
            }

            if isWebsiteGroupExpanded(group.id) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(group.children) { child in
                        blockRow(child, displayLabel: nestedTargetLabel(for: child, in: group), isNested: true)
                    }
                }
                .padding(.top, 8)
                .padding(.leading, 34)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(BrutalTheme.accent.opacity(0.35))
                        .frame(width: 1)
                        .padding(.leading, 17)
                        .padding(.vertical, 6)
                }
            }
        }
        .animation(.easeInOut(duration: 0.16), value: isWebsiteGroupExpanded(group.id))
    }

    private func websiteGroupHeader(_ group: WebsiteBlockGroup) -> some View {
        let status = groupStatus(for: group)

        return HStack(spacing: 12) {
            disclosureButton(for: group.id)
            targetIcon(forHost: group.id)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(group.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    statusPill(label: status.label, foregroundColor: status.foregroundColor, backgroundColor: status.backgroundColor)
                    nestedCountBadge(group.nestedCount)
                }
                Text("Subdomain and path-specific blocks for \(group.id).")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(BrutalTheme.surface.opacity(0.4)))
        .contextMenu {
            Button(isWebsiteGroupExpanded(group.id) ? "Collapse nested blocks" : "Expand nested blocks") {
                toggleWebsiteGroup(group.id)
            }
        }
    }

    private func blockRow(
        _ row: BlockingRuleRow,
        displayLabel: String? = nil,
        isNested: Bool = false,
        disclosureGroupID: String? = nil,
        nestedCount: Int? = nil
    ) -> some View {
        HStack(spacing: 12) {
            if let disclosureGroupID {
                disclosureButton(for: disclosureGroupID)
            }
            targetIcon(for: row.rule.target, compact: isNested)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(displayLabel ?? row.targetLabel)
                        .font(.system(size: isNested ? 12 : 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    statusPill(
                        label: row.rule.enabled ? "BLOCKED" : "VIEWABLE",
                        foregroundColor: row.rule.enabled ? .white : BrutalTheme.textSecondary,
                        backgroundColor: row.rule.enabled ? BrutalTheme.warning : BrutalTheme.surface.opacity(0.7)
                    )
                    if let nestedCount, nestedCount > 0 {
                        nestedCountBadge(nestedCount)
                    }
                }
                Text(blockDescription(for: row))
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            Spacer()

            Toggle(row.rule.enabled ? "On" : "Off", isOn: Binding(
                get: { row.rule.enabled },
                set: { enabled in setBlock(row.rule, enabled: enabled) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()

            Button(role: .destructive) {
                deleteBlock(row.rule)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete block")
        }
        .padding(isNested ? 8 : 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(BrutalTheme.surface.opacity(isNested ? 0.24 : 0.4)))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isNested ? BrutalTheme.accentMuted.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contextMenu {
            if let disclosureGroupID {
                Button(isWebsiteGroupExpanded(disclosureGroupID) ? "Collapse nested blocks" : "Expand nested blocks") {
                    toggleWebsiteGroup(disclosureGroupID)
                }
            }
            Button(row.rule.enabled ? "Turn off" : "Turn on") { setBlock(row.rule, enabled: !row.rule.enabled) }
            Button("Delete", role: .destructive) { deleteBlock(row.rule) }
        }
    }

    private func websiteGroupKey(for target: BlockTarget, parentHosts: Set<String>) -> String? {
        guard target.type == .domain, let host = target.websiteHost else { return nil }
        if let explicitParent = parentHosts
            .filter({ host == $0 || host.hasSuffix(".\($0)") })
            .min(by: { lhs, rhs in
                let lhsCount = lhs.split(separator: ".").count
                let rhsCount = rhs.split(separator: ".").count
                if lhsCount != rhsCount { return lhsCount < rhsCount }
                return lhs < rhs
            }) {
            return explicitParent
        }
        return registrableWebsiteHost(for: host)
    }

    private func registrableWebsiteHost(for host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }

        let commonSecondLevelSuffixes: Set<String> = ["ac", "co", "com", "edu", "gov", "net", "org"]
        let secondLevel = labels[labels.count - 2]
        if labels.last?.count == 2, commonSecondLevelSuffixes.contains(secondLevel) {
            return labels.suffix(3).joined(separator: ".")
        }

        return labels.suffix(2).joined(separator: ".")
    }

    private func nestedTargetLabel(for row: BlockingRuleRow, in group: WebsiteBlockGroup) -> String {
        guard row.rule.target.displayName == nil,
              row.rule.target.type == .domain,
              let host = row.rule.target.websiteHost else {
            return row.targetLabel
        }

        if host == group.id {
            return row.rule.target.websitePath ?? host
        }
        if let path = row.rule.target.websitePath {
            return "\(host)\(path)"
        }
        return host
    }

    private func isWebsiteGroupExpanded(_ groupID: String) -> Bool {
        !collapsedWebsiteGroupIDs.contains(groupID)
    }

    private func toggleWebsiteGroup(_ groupID: String) {
        if collapsedWebsiteGroupIDs.contains(groupID) {
            collapsedWebsiteGroupIDs.remove(groupID)
        } else {
            collapsedWebsiteGroupIDs.insert(groupID)
        }
    }

    private func disclosureButton(for groupID: String) -> some View {
        Button {
            toggleWebsiteGroup(groupID)
        } label: {
            Image(systemName: isWebsiteGroupExpanded(groupID) ? "chevron.down" : "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 16, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isWebsiteGroupExpanded(groupID) ? "Collapse nested blocks" : "Expand nested blocks")
    }

    private func statusPill(label: String, foregroundColor: Color, backgroundColor: Color) -> some View {
        Text(label)
            .font(BrutalTheme.captionMono)
            .foregroundColor(foregroundColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(backgroundColor))
    }

    private func nestedCountBadge(_ count: Int) -> some View {
        Text("\(count) nested")
            .font(BrutalTheme.captionMono)
            .foregroundColor(BrutalTheme.textTertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(BrutalTheme.accentMuted.opacity(0.8)))
    }

    private func groupStatus(for group: WebsiteBlockGroup) -> (label: String, foregroundColor: Color, backgroundColor: Color) {
        let rows = group.allRows
        let enabledCount = rows.filter { $0.rule.enabled }.count
        if enabledCount == 0 {
            return ("VIEWABLE", BrutalTheme.textSecondary, BrutalTheme.surface.opacity(0.7))
        }
        if enabledCount == rows.count {
            return ("BLOCKED", .white, BrutalTheme.warning)
        }
        return ("MIXED", .white, BrutalTheme.accent.opacity(0.85))
    }

    private func blockDescription(for row: BlockingRuleRow) -> String {
        guard row.rule.enabled else { return "Allowed. Switch on to block it again." }
        switch row.rule.target.type {
        case .domain:
            if row.rule.target.isWebsitePathTarget {
                return "This website path is not viewable until you switch it off. Other pages on the site stay allowed."
            }
            return "Website is not viewable until you switch this off."
        case .app:
            return "App is hidden when opened until you switch this off."
        case .category:
            return "Category is blocked until you switch this off."
        }
    }

    private var shouldShowHelperCard: Bool {
        if helperSetupStatus != nil { return true }
        switch viewModel.helperUIState {
        case .notNeeded: return false
        case .healthy, .notInstalled, .needsUpgrade, .unhealthy: return true
        }
    }

    private var helperStatusCard: some View {
        GlassCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: helperIcon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(helperColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Website blocking helper")
                        .font(BrutalTheme.headingFont)
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(helperMessage)
                        .font(BrutalTheme.bodyMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if helperShowsSetupButton {
                        HStack(spacing: 10) {
                            Button(helperSetupButtonTitle) {
                                installOrUpgradeDomainHelper()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isInstallingHelper)

                            if isInstallingHelper {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                        .padding(.top, 4)
                    }

                    if let helperSetupStatus {
                        Text(helperSetupStatus)
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
        }
    }

    private var bulkActionsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Safety")
                            .font(BrutalTheme.headingFont)
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text(diagnosticsSummary)
                            .font(BrutalTheme.bodyMono)
                            .foregroundColor(BrutalTheme.textSecondary)
                    }
                    Spacer()
                    Button("Run diagnostics") {
                        Task { await loadDiagnostics() }
                    }
                    .buttonStyle(.bordered)
                    Button("Turn off all blocks", role: .destructive) {
                        turnOffAllBlocks()
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRunningBulkAction)
                }

                if let bulkActionStatus {
                    Text(bulkActionStatus)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }
            }
        }
    }

    private var diagnosticsSummary: String {
        guard let diagnosticsReport else {
            return "Blocks are controlled by their switches. Diagnostics can verify helper and recovery state."
        }
        switch diagnosticsReport.overallSeverity {
        case .healthy:
            return "Blocking diagnostics are healthy. \(diagnosticsReport.activeBlockCount) block(s) are on."
        case .degraded:
            return "Diagnostics found a helper or recovery issue. Website blocks may need setup or repair."
        case .broken:
            return "Diagnostics found a broken blocking state that needs attention."
        }
    }

    private var helperIcon: String {
        switch viewModel.helperUIState {
        case .notNeeded: return "checkmark.circle"
        case .healthy: return "lock.shield.fill"
        case .notInstalled: return "lock.open.trianglebadge.exclamationmark"
        case .needsUpgrade: return "arrow.triangle.2.circlepath"
        case .unhealthy: return "exclamationmark.triangle.fill"
        }
    }

    private var helperColor: Color {
        switch viewModel.helperUIState {
        case .notNeeded, .healthy: return BrutalTheme.positive
        case .notInstalled, .needsUpgrade: return BrutalTheme.warning
        case .unhealthy: return BrutalTheme.danger
        }
    }

    private var helperMessage: String {
        switch viewModel.helperUIState {
        case .notNeeded:
            return "No website blocks are on. App blocking runs locally through frontmost-app observation."
        case .healthy:
            return "Website blocks are ready. The helper will make blocked websites unviewable until their switch is turned off."
        case .notInstalled:
            return "Website blocks are on, but system-wide website enforcement needs one-time helper setup."
        case .needsUpgrade:
            return "The website blocking helper should be upgraded before enforcing website blocks."
        case let .unhealthy(message):
            return "Helper reported a problem: \(message)"
        }
    }

    private var helperShowsSetupButton: Bool {
        switch viewModel.helperUIState {
        case .notInstalled, .needsUpgrade:
            return true
        case .notNeeded, .healthy, .unhealthy:
            return false
        }
    }

    private var helperSetupButtonTitle: String {
        if case .needsUpgrade = viewModel.helperUIState { return "Upgrade helper" }
        return "Set up helper once"
    }

    private var targetPlaceholder: String {
        switch newTargetType {
        case .domain: return "example.com or example.com/path"
        case .app: return "Bundle ID or app name"
        case .category: return "Category name"
        }
    }

    private var pathBlockNoticeMessage: String {
        let target = pathBlockNoticeTarget ?? "this website path"
        return "\(target) is a path-specific website block. time.md leaves the rest of the site accessible by checking and redirecting the active browser tab. macOS may ask time.md or osascript to control your browser; choose Allow for path blocks to work."
    }

    private func addBlock() {
        do {
            viewModel.draft = BlockingRuleDraft(
                targetType: newTargetType,
                targetValue: newTargetValue,
                displayName: newDisplayName,
                enabled: true,
                enforcementMode: newTargetType == .domain ? .domainNetwork : .appFocus
            )
            let savedRule = try viewModel.saveDraft()
            newTargetValue = ""
            newDisplayName = ""
            viewModel.resetDraft(type: newTargetType)
            if savedRule.target.isWebsitePathTarget {
                pathBlockNoticeTarget = savedRule.target.displayName ?? savedRule.target.value
            }
            afterRuleChange(affectedDomain: requiresDomainHelper(savedRule.target))
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func setBlock(_ rule: BlockRule, enabled: Bool) {
        do {
            try viewModel.toggleRule(rule, enabled: enabled)
            afterRuleChange(affectedDomain: requiresDomainHelper(rule.target))
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func deleteBlock(_ rule: BlockRule) {
        do {
            try viewModel.deleteRule(id: rule.id)
            afterRuleChange(affectedDomain: requiresDomainHelper(rule.target))
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func turnOffAllBlocks() {
        isRunningBulkAction = true
        do {
            try viewModel.turnOffAllBlocks()
            bulkActionStatus = "All blocks are off. Websites and apps are viewable again."
        } catch {
            bulkActionStatus = error.localizedDescription
        }
        Task {
            if appEnvironment.mode == .live {
                await reconcileDomainBlocks()
            }
            await reloadBlockingState()
            isRunningBulkAction = false
        }
    }

    private func requiresDomainHelper(_ target: BlockTarget) -> Bool {
        target.type == .domain && !target.isWebsitePathTarget
    }

    private func afterRuleChange(affectedDomain: Bool) {
        Task {
            if affectedDomain {
                if appEnvironment.mode == .live {
                    await reconcileDomainBlocks()
                }
                await reloadBlockingState()
            } else {
                await loadDiagnostics()
            }
        }
    }

    private func installOrUpgradeDomainHelper() {
        isInstallingHelper = true
        helperSetupStatus = appEnvironment.mode == .demo
            ? "Demo mode simulates the helper; no system files are changed."
            : "macOS will ask once so time.md can install its website blocking helper."
        Task {
            if appEnvironment.mode == .live {
                do {
                    _ = try await PrivilegedDomainBlockHelperClient.shared.installOrUpgrade(withConsent: .approvedForDomainBlocking)
                    helperSetupStatus = "Helper installed. Website blocks now apply without another password prompt."
                    await reconcileDomainBlocks()
                } catch {
                    helperSetupStatus = error.localizedDescription
                }
            }
            isInstallingHelper = false
            await reloadBlockingState()
        }
    }

    private func reloadBlockingState(reconcileDomains: Bool = false) async {
        viewModel = await viewModel.loaded()
        if reconcileDomains {
            await reconcileDomainBlocks()
            viewModel = await viewModel.loaded()
        }
        await loadDiagnostics()
    }

    private func reconcileDomainBlocks() async {
        do {
            _ = try await DomainBlockEnforcer(helper: PrivilegedDomainBlockHelperClient.shared).reconcileActiveDomainBlocks(now: Date())
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func loadDiagnostics() async {
        guard appEnvironment.mode == .live else {
            diagnosticsReport = nil
            return
        }
        diagnosticsReport = await diagnosticsService.report()
    }

    @ViewBuilder
    private func targetIcon(for target: BlockTarget, compact: Bool = false) -> some View {
        if target.type == .domain, let host = target.websiteHost {
            targetIcon(forHost: host, compact: compact)
        } else {
            targetIcon(target.type, compact: compact)
        }
    }

    private func targetIcon(forHost host: String, compact: Bool = false) -> some View {
        WebsiteFaviconView(host: host, compact: compact)
    }

    private func targetIcon(_ type: BlockTargetType, compact: Bool = false) -> some View {
        Image(systemName: {
            switch type {
            case .domain: return "globe"
            case .app: return "app.badge"
            case .category: return "square.grid.2x2"
            }
        }())
        .font(.system(size: compact ? 12 : 14, weight: .semibold))
        .foregroundColor(BrutalTheme.accent)
        .frame(width: compact ? 22 : 26, height: compact ? 22 : 26)
        .background(Circle().fill(BrutalTheme.accentMuted.opacity(compact ? 0.75 : 1)))
    }
}

private struct WebsiteFaviconView: View {
    let host: String
    var compact = false

    @State private var image: NSImage?

    private var size: CGFloat { compact ? 22 : 26 }
    private var iconSize: CGFloat { compact ? 15 : 18 }

    var body: some View {
        ZStack {
            Circle()
                .fill(BrutalTheme.accentMuted.opacity(compact ? 0.75 : 1))

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: compact ? 3 : 4, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 1, x: 0, y: 0.5)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .task(id: host) {
            await loadFavicon()
        }
        .help(host)
    }

    @MainActor
    private func loadFavicon() async {
        image = nil
        let data = await DataAccessContext.withScopeIfNeeded(.screen(.blocking)) {
            await WebsiteFaviconProvider.shared.faviconData(for: host)
        }
        guard !Task.isCancelled, let data, let loadedImage = NSImage(data: data) else { return }
        image = loadedImage
    }
}

#Preview {
    BlockingView()
        .padding()
        .frame(width: 900, height: 720)
}
