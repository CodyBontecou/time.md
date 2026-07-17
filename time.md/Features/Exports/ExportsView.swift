import SwiftUI
import UniformTypeIdentifiers

@MainActor
private func appDisplayName(_ app: String) -> String {
    AppNameDisplay.displayName(for: app, mode: .short)
}

@MainActor
private func compareAppNames(_ lhs: String, _ rhs: String) -> Bool {
    appDisplayName(lhs).localizedStandardCompare(appDisplayName(rhs)) == .orderedAscending
}

struct ExportsView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @State private var selectedFormat: ExportFormat = .csv
    @State private var selectedAdditionalFormats: Set<ExportFormat> = []
    @State private var isExporting = false
    @State private var showSuccess = false
    @State private var lastDeliveryResults: [ExportDeliveryResult] = []
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showPreview = false
    @State private var isLoadingPreview = false
    @State private var exportPreview: TimeMdExportPreview?
    @State private var previewErrorMessage: String?
    @State private var copiedPreviewFileID: String?

    // Export navigation
    @State private var selectedExportPane: ExportPane = .configure
    @State private var exportSearchText: String = ""

    // Export mode
    @State private var exportMode: ExportMode = .general

    // Section selection (for general mode, a curated subset; for extensive, everything)
    @State private var sectionSelection = ExportAutomationFormState.generalSectionSelection

    // Filter presets
    @State private var filterPresetStore = ExportFilterPresetStore()
    @State private var selectedPresetId: UUID?
    @State private var editingPreset: ExportFilterPreset?
    @State private var availableApps: [String] = []
    @State private var availableCategories: [String] = []

    // Custom date range for export
    @State private var showDatePicker = false
    @State private var customStartDate: Date?
    @State private var customEndDate: Date?

    // Direct source/app/category filtering
    @State private var selectedUsageSources: Set<UsageSource> = UsageSource.all
    @State private var selectedApps: Set<String> = []
    @State private var selectedCategories: Set<String> = []
    @State private var showAppPicker = false
    @State private var showCategoryPicker = false

    // Export destination and filenames
    @State private var exportDirectory: URL? = ExportSettings.load().resolveDefaultExportDirectory()
    @State private var selectedDeliveryKind: ExportDeliveryKind = ExportSettings.load().resolvedDeliveryDestination.kind
    @State private var apiDestination: ExternalAPIExportDestination = ExportSettings.load().rememberedExternalAPIDestination ?? ExternalAPIExportDestination()
    @State private var apiSecretInput = ""
    @State private var apiHasSavedSecret = false
    @State private var apiStatusMessage: String?
    @State private var apiStatusIsError = false
    @State private var isTestingAPI = false
    @State private var exportFilenameTemplate = ExportSettings.load().resolvedExportFilenameTemplate
    @State private var autoExportFilenameTemplate = ExportSettings.load().resolvedAutoSaveFilenameTemplate
    @State private var showDirectoryPicker = false

    // Progress
    @State private var exportProgress = ExportProgress()

    // Automation
    private var scheduleStore: ExportScheduleStore { ScheduledExportEnvironment.store }
    private var scheduleRunner: ScheduledExportRunner { ScheduledExportEnvironment.runner }
    @State private var scheduleHour: Int = 8
    @State private var scheduleMinute: Int = 0
    @State private var scheduleRange: RelativeDateRange = .yesterday
    @State private var isRunningScheduleNow = false
    @State private var isFormattedAutoExportEnabled = ExportSettings.load().isFormattedAutoSaveExplicitlyEnabled
    @State private var hydratedAutomationState: ExportAutomationFormState?

    var body: some View {
        HStack(spacing: 0) {
            exportNavigationPane
                .frame(width: 252)

            Rectangle()
                .fill(BrutalTheme.border)
                .frame(width: 1)

            exportDetailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BrutalTheme.background)
        .sheet(item: $editingPreset) { initialPreset in
            PresetEditorWrapper(
                initialPreset: initialPreset,
                availableApps: availableApps,
                onSave: { preset in
                    if filterPresetStore.presets.contains(where: { $0.id == preset.id }) {
                        filterPresetStore.updatePreset(preset)
                    } else {
                        filterPresetStore.addPreset(preset)
                    }
                    selectedPresetId = preset.id
                    selectedUsageSources = preset.resolvedUsageSources
                    editingPreset = nil
                },
                onCancel: {
                    editingPreset = nil
                }
            )
        }
        .sheet(isPresented: $showAppPicker) {
            appPickerSheet
        }
        .sheet(isPresented: $showCategoryPicker) {
            categoryPickerSheet
        }
        .sheet(isPresented: $showPreview) {
            exportPreviewSheet
        }
        .onScreenTask(.export) {
            hydrateScheduleStateFromStore()
            hydrateDeliveryStateFromSettings()
            await loadAvailableData()
        }
        .onChange(of: selectedFormat) { _, _ in persistAutoSaveSettingsIfUserConfigured() }
        .onChange(of: sectionSelection) { _, _ in persistAutoSaveSettingsIfUserConfigured() }
        .onChange(of: selectedUsageSources) { _, _ in persistAutoSaveSettingsIfUserConfigured() }
        .onChange(of: scheduleRange) { _, _ in persistAutoSaveSettingsIfUserConfigured() }
        .onChange(of: exportFilenameTemplate) { _, _ in persistFilenameTemplates() }
        .onChange(of: autoExportFilenameTemplate) { _, _ in persistFilenameTemplates() }
    }

    private func hydrateScheduleStateFromStore() {
        let state: ExportAutomationFormState
        if let schedule = scheduleStore.schedule {
            state = ExportAutomationFormState(schedule: schedule)
        } else {
            let settings = ExportSettings.load()
            state = ExportAutomationFormState(
                selectedFormat: settings.resolvedAutoSaveExportFormat,
                sectionSelection: settings.resolvedAutoSaveExportSections,
                usageSources: settings.resolvedAutoSaveUsageSources,
                scheduleRange: settings.resolvedAutoSaveRelativeDateRange
            )
        }

        let settings = ExportSettings.load()
        isFormattedAutoExportEnabled = settings.isFormattedAutoSaveExplicitlyEnabled
        exportFilenameTemplate = settings.resolvedExportFilenameTemplate
        autoExportFilenameTemplate = settings.resolvedAutoSaveFilenameTemplate
        applyAutomationFormState(state)
        hydratedAutomationState = state
    }

    private func hydrateDeliveryStateFromSettings() {
        let settings = ExportSettings.load()
        let destination = settings.resolvedDeliveryDestination
        selectedDeliveryKind = destination.kind
        exportDirectory = settings.resolveDefaultExportDirectory()
        if let api = settings.rememberedExternalAPIDestination {
            apiDestination = api
        }
        let savedSecret = try? KeychainExternalAPIExportCredentialStore().readSecret(credentialID: apiDestination.credentialID)
        apiHasSavedSecret = !(savedSecret ?? "").isEmpty
    }

    private var currentAutomationFormState: ExportAutomationFormState {
        ExportAutomationFormState(
            selectedFormat: selectedFormat,
            sectionSelection: sectionSelection,
            exportMode: exportMode,
            usageSources: selectedUsageSources,
            scheduleHour: scheduleHour,
            scheduleMinute: scheduleMinute,
            scheduleRange: scheduleRange
        )
    }

    private var selectedExportFormats: [ExportFormat] {
        ExportFormat.allCases.filter { format in
            format == selectedFormat || selectedAdditionalFormats.contains(format)
        }
    }

    private var usageSourceSummary: String {
        sourceSummary(selectedUsageSources)
    }

    private func sourceSummary(_ sources: Set<UsageSource>) -> String {
        if sources == UsageSource.all { return "All" }
        return UsageSource.allCases
            .filter { sources.contains($0) }
            .map(\.displayName)
            .joined(separator: " + ")
    }

    private var selectedFormatSummary: String {
        let formats = selectedExportFormats
        if formats.count <= 2 {
            return formats.map(\.displayName).joined(separator: " + ")
        }
        return "\(formats.count) formats"
    }

    private var selectedFormatDetail: String {
        selectedExportFormats.map(\.displayName).joined(separator: ", ")
    }

    private var selectedFormatExportButtonTitle: String {
        selectedExportFormats.count == 1 ? "Export \(selectedFormat.displayName)" : "Export \(selectedExportFormats.count) Formats"
    }

    private func isFormatSelected(_ format: ExportFormat) -> Bool {
        format == selectedFormat || selectedAdditionalFormats.contains(format)
    }

    private func toggleExportFormat(_ format: ExportFormat) {
        var formats = selectedExportFormats
        if formats.contains(format) {
            guard formats.count > 1 else { return }
            formats.removeAll { $0 == format }
        } else {
            formats.append(format)
        }

        let orderedFormats = ExportFormat.allCases.filter { formats.contains($0) }
        selectedFormat = orderedFormats.first ?? .csv
        selectedAdditionalFormats = Set(orderedFormats.dropFirst())
    }

    private func persistAutoSaveSettingsIfUserConfigured() {
        persistAutoSaveSettings()
    }

    private func persistAutoSaveSettings(
        forcePersist: Bool = false,
        forceEnableFormattedAutoSave: Bool = false,
        formattedAutoSaveEnabledOverride: Bool? = nil
    ) {
        let state = currentAutomationFormState
        var settings = ExportSettings.load()
        let shouldEnableFormattedAutoSave = forceEnableFormattedAutoSave || (formattedAutoSaveEnabledOverride ?? isFormattedAutoExportEnabled)

        guard forcePersist
                || forceEnableFormattedAutoSave
                || hydratedAutomationState != state
                || settings.isFormattedAutoSaveExplicitlyEnabled != shouldEnableFormattedAutoSave else { return }

        settings.setAutoSaveExport(
            format: selectedFormat,
            sections: sectionSelection,
            usageSources: selectedUsageSources,
            relativeDateRange: scheduleRange,
            enableFormattedExport: shouldEnableFormattedAutoSave
        )
        isFormattedAutoExportEnabled = shouldEnableFormattedAutoSave
        hydratedAutomationState = state

        if shouldEnableFormattedAutoSave {
            ScreenTimeAutoSaveWriter.shared.requestWrite(delay: 1)
        }
    }

    private func persistFilenameTemplates() {
        var settings = ExportSettings.load()
        let previousAutoExportFilenameTemplate = settings.resolvedAutoSaveFilenameTemplate

        settings.setExportFilenameTemplate(exportFilenameTemplate)
        settings.setAutoSaveFilenameTemplate(autoExportFilenameTemplate)

        if isFormattedAutoExportEnabled {
            let newAutoExportFilenameTemplate = settings.resolvedAutoSaveFilenameTemplate
            if previousAutoExportFilenameTemplate != newAutoExportFilenameTemplate {
                removeFormattedAutoExportFiles(named: previousAutoExportFilenameTemplate)
            }
            ScreenTimeAutoSaveWriter.shared.requestWrite(delay: 2)
        }
    }

    private func removeFormattedAutoExportFiles(named filenameTemplate: String) {
        let directory = exportDirectory ?? Self.defaultExportDirectoryURL
        for format in ExportFormat.allCases {
            let candidate = directory
                .appendingPathComponent(filenameTemplate)
                .appendingPathExtension(format.fileExtension)
            try? FileManager.default.removeItem(at: candidate)
        }
    }

    private func applyAutomationFormState(_ state: ExportAutomationFormState) {
        scheduleHour = state.scheduleHour
        scheduleMinute = state.scheduleMinute
        scheduleRange = state.scheduleRange
        selectedFormat = state.selectedFormat
        selectedAdditionalFormats.remove(state.selectedFormat)
        sectionSelection = state.sectionSelection
        selectedUsageSources = state.usageSources
        exportMode = state.exportMode
    }

    // MARK: - Export Mode

    enum ExportPaneGroup: String, CaseIterable {
        case configure = "Configure"
        case refine = "Refine"
        case deliver = "Deliver"
    }

    enum ExportPane: String, CaseIterable, Identifiable {
        case configure
        case filters
        case destination
        case automation
        case run

        var id: String { rawValue }

        var group: ExportPaneGroup {
            switch self {
            case .configure: return .configure
            case .filters: return .refine
            case .destination, .automation, .run: return .deliver
            }
        }

        var title: String {
            switch self {
            case .configure: return String(localized: "Configure")
            case .filters: return String(localized: "Filters")
            case .destination: return String(localized: "Destination")
            case .automation: return String(localized: "Automation")
            case .run: return String(localized: "Run Export")
            }
        }

        var subtitle: String {
            switch self {
            case .configure: return String(localized: "Choose the export mode, file format, and data sections.")
            case .filters: return String(localized: "Narrow exports by sources, presets, apps, and categories.")
            case .destination: return String(localized: "Control where exports are written and how files are named.")
            case .automation: return String(localized: "Keep formatted files fresh or schedule recurring exports.")
            case .run: return String(localized: "Review the current configuration and create the file.")
            }
        }

        var systemImage: String {
            switch self {
            case .configure: return "slider.horizontal.3"
            case .filters: return "line.3.horizontal.decrease.circle"
            case .destination: return "folder"
            case .automation: return "clock.arrow.circlepath"
            case .run: return "square.and.arrow.up"
            }
        }
    }

    enum ExportMode: String, CaseIterable, Identifiable {
        case general
        case extensive
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return String(localized: "General")
            case .extensive: return String(localized: "Extensive")
            case .custom: return String(localized: "Custom")
            }
        }

        var description: String {
            switch self {
            case .general: return String(localized: "Summary, top apps, categories, and trends")
            case .extensive: return String(localized: "Every section, including raw sessions, web history, analytics, and input tracking")
            case .custom: return String(localized: "Your saved or manually selected data sections")
            }
        }

        var systemImage: String {
            switch self {
            case .general: return "doc.plaintext"
            case .extensive: return "doc.on.doc"
            case .custom: return "slider.horizontal.3"
            }
        }
    }

    // MARK: - Header

    private var effectiveStartDate: Date {
        customStartDate ?? filters.startDate
    }

    private var effectiveEndDate: Date {
        customEndDate ?? filters.endDate
    }

    private var hasCustomDateRange: Bool {
        customStartDate != nil || customEndDate != nil
    }

    private var dateRangeLabel: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return "\(formatter.string(from: effectiveStartDate)) – \(formatter.string(from: effectiveEndDate))"
    }

    private var filteredExportPaneGroups: [(group: ExportPaneGroup, panes: [ExportPane])] {
        let query = exportSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return ExportPaneGroup.allCases.compactMap { group in
            let panes = ExportPane.allCases.filter { pane in
                pane.group == group && (query.isEmpty || pane.title.lowercased().contains(query) || pane.subtitle.lowercased().contains(query))
            }
            guard !panes.isEmpty else { return nil }
            return (group, panes)
        }
    }

    private var exportNavigationPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Export")
                    .font(.system(size: 24, weight: .semibold, design: .default))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .tracking(-0.7)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)

                    TextField("Search export", text: $exportSearchText)
                        .textFieldStyle(.plain)
                        .font(BrutalTheme.labelFont)
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .fill(BrutalTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
                )
            }
            .padding(.top, 22)
            .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(filteredExportPaneGroups, id: \.group) { section in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(section.group.rawValue.uppercased())
                                .font(.system(size: 11, weight: .semibold, design: .default))
                                .foregroundColor(BrutalTheme.textTertiary)

                            VStack(spacing: 4) {
                                ForEach(section.panes) { pane in
                                    exportNavigationButton(pane)
                                }
                            }
                        }
                    }

                    exportSidebarSummary
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                Button {
                    presentExportPreview()
                } label: {
                    HStack(spacing: 8) {
                        if isLoadingPreview {
                            ProgressView()
                                .scaleEffect(0.65)
                                .tint(BrutalTheme.textSecondary)
                        } else {
                            Image(systemName: "eye")
                                .font(.system(size: 12, weight: .semibold))
                        }

                        Text(isLoadingPreview ? "Preparing Preview…" : "Preview")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(BrutalTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                            .fill(BrutalTheme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                            .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isLoadingPreview || isExporting || sectionSelection.isEmpty)

                Button {
                    selectedExportPane = .run
                    Task { await performExport() }
                } label: {
                    HStack(spacing: 8) {
                        if isExporting {
                            ProgressView()
                                .scaleEffect(0.65)
                                .tint(BrutalTheme.activeButtonText)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                        }

                        Text(isExporting ? "Exporting…" : selectedFormatExportButtonTitle)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(BrutalTheme.activeButtonText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                            .fill(isExporting || sectionSelection.isEmpty ? BrutalTheme.accent.opacity(0.45) : BrutalTheme.accent)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isExporting || sectionSelection.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
        .background(BrutalTheme.surfaceAlt.opacity(0.42))
    }

    private func exportNavigationButton(_ pane: ExportPane) -> some View {
        let isSelected = selectedExportPane == pane

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedExportPane = pane
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textSecondary)
                    .frame(width: 18)

                Text(pane.title)
                    .font(.system(size: 13, weight: .medium, design: .default))
                    .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(isSelected ? BrutalTheme.neutralSurface : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var exportSidebarSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CURRENT EXPORT")
                .font(.system(size: 11, weight: .semibold, design: .default))
                .foregroundColor(BrutalTheme.textTertiary)

            VStack(spacing: 0) {
                exportSummaryRow("Mode", value: exportMode.title, icon: exportMode.systemImage)
                exportMiniDivider
                exportSummaryRow("Formats", value: selectedFormatSummary, icon: selectedExportFormats.count == 1 ? selectedFormat.systemImage : "doc.on.doc")
                exportMiniDivider
                exportSummaryRow("Sections", value: "\(sectionSelection.count) selected", icon: "checklist")
                exportMiniDivider
                exportSummaryRow("Sources", value: usageSourceSummary, icon: "square.stack.3d.up")
                exportMiniDivider
                exportSummaryRow("Range", value: dateRangeLabel, icon: "calendar")
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surface.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
        }
    }

    private func exportSummaryRow(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 14)

            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(BrutalTheme.textTertiary)

            Spacer(minLength: 0)

            Text(verbatim: value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(height: 30)
    }

    private var exportMiniDivider: some View {
        Rectangle()
            .fill(BrutalTheme.border.opacity(0.75))
            .frame(height: 1)
            .padding(.leading, 22)
    }

    private var exportDetailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection
                selectedExportContent
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scrollIndicators(.automatic)
    }

    @ViewBuilder
    private var selectedExportContent: some View {
        switch selectedExportPane {
        case .configure:
            exportModeSection
            formatSelectionSection
            sectionSelectionSection
        case .filters:
            filterSection
        case .destination:
            destinationSection
        case .automation:
            automationSection
        case .run:
            exportSummarySection
            if showSuccess || showError {
                statusSection
            }
        }

        if selectedExportPane != .run, showSuccess || showError {
            statusSection
        }
    }

    private func exportPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
    }

    private var headerSection: some View {
        exportPanel {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .fill(BrutalTheme.neutralSurface)
                    Image(systemName: selectedExportPane.systemImage)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedExportPane.title)
                        .font(.system(size: 16, weight: .semibold, design: .default))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(selectedExportPane.subtitle)
                        .font(BrutalTheme.copyFont)
                        .foregroundColor(BrutalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button {
                    if customStartDate == nil { customStartDate = filters.startDate }
                    if customEndDate == nil { customEndDate = filters.endDate }
                    showDatePicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11, weight: .semibold))
                        Text(LocalizedStringKey(dateRangeLabel))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))

                        if hasCustomDateRange {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(BrutalTheme.accent)
                        }
                    }
                    .foregroundColor(hasCustomDateRange ? BrutalTheme.accent : BrutalTheme.textSecondary)
                }
                .buttonStyle(GeistSegmentedButtonStyle(isSelected: hasCustomDateRange))
                .popover(isPresented: $showDatePicker, arrowEdge: .bottom) {
                    ExportDateRangePicker(
                        startDate: Binding(
                            get: { customStartDate ?? filters.startDate },
                            set: { customStartDate = $0 }
                        ),
                        endDate: Binding(
                            get: { customEndDate ?? filters.endDate },
                            set: { customEndDate = $0 }
                        ),
                        onReset: {
                            customStartDate = nil
                            customEndDate = nil
                        },
                        onDone: {
                            showDatePicker = false
                        }
                    )
                }
            }
        }
    }

    // MARK: - Export Mode Section

    private var exportModeSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 16) {
                Text("Export Mode")
                    .geistSectionTitle()

                HStack(spacing: 12) {
                    ForEach(ExportMode.allCases) { mode in
                        let isSelected = exportMode == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                exportMode = mode
                                applySectionDefaults(for: mode)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(isSelected ? BrutalTheme.accent : BrutalTheme.accent.opacity(0.1))
                                        .frame(width: 40, height: 40)

                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(isSelected ? .white : BrutalTheme.accent)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mode.title)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(BrutalTheme.textPrimary)

                                    Text(mode.description)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(BrutalTheme.textTertiary)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(isSelected ? BrutalTheme.accent.opacity(0.1) : Color.clear)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
                                    )
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func applySectionDefaults(for mode: ExportMode) {
        switch mode {
        case .general:
            sectionSelection = ExportAutomationFormState.generalSectionSelection
        case .extensive:
            sectionSelection = .full
        case .custom:
            break
        }
    }

    // MARK: - Section Selection

    private var sectionSelectionSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Data Sections")
                        .geistSectionTitle()

                    Spacer()

                    Text("\(sectionSelection.count) selected")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                // Basic sections
                sectionGroup("Screen Time", sections: ExportSection.basicSections)

                // Web sections
                sectionGroup("Web Browsing", sections: ExportSection.webBrowsingSections)

                // Analytics sections
                sectionGroup("Analytics", sections: ExportSection.analyticsSections)
            }
        }
    }

    private func sectionGroup(_ title: String, sections: [ExportSection]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(0.5)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                ForEach(sections) { section in
                    sectionToggle(section)
                }
            }
        }
    }

    private func sectionToggle(_ section: ExportSection) -> some View {
        let isSelected = sectionSelection.contains(section)

        return Button {
            withAnimation(.easeInOut(duration: 0.1)) {
                sectionSelection.toggle(section)
                exportMode = ExportAutomationFormState.exportMode(for: sectionSelection)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text(section.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)
                        .lineLimit(1)

                    Text(section.description)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary.opacity(0.4))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? BrutalTheme.accent.opacity(0.06) : Color(NSColor.controlBackgroundColor).opacity(0.5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? BrutalTheme.accent.opacity(0.3) : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Filter Section

    private var filterSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Filters")
                        .geistSectionTitle()

                    Spacer()

                    Button {
                        editingPreset = ExportFilterPreset(name: "", usageSources: selectedUsageSources)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("New Preset")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(BrutalTheme.accent)
                    }
                    .buttonStyle(.plain)
                }

                sourceFilterRow

                Divider().opacity(0.3)

                // Filter presets
                presetSelector

                // Show active preset filters summary
                if let preset = selectedPreset, preset.hasFilters {
                    activeFiltersDisplay(preset)
                }

                Divider().opacity(0.3)

                // Direct app filtering
                appFilterRow

                // Direct category filtering
                categoryFilterRow

                // Active filter summary
                if !selectedApps.isEmpty || !selectedCategories.isEmpty {
                    directFilterSummary
                }
            }
        }
    }

    private var sourceFilterRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sources")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text("Choose any combination of Mac, Web, and iOS usage")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                Spacer()

                if selectedUsageSources != UsageSource.all {
                    Button("Select All") {
                        withAnimation { selectedUsageSources = UsageSource.all }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)
                }
            }

            HStack(spacing: 8) {
                ForEach(UsageSource.allCases) { source in
                    sourceToggle(source)
                }
            }
        }
    }

    private func sourceToggle(_ source: UsageSource) -> some View {
        let isSelected = selectedUsageSources.contains(source)

        return Button {
            withAnimation(.easeInOut(duration: 0.12)) {
                if isSelected {
                    guard selectedUsageSources.count > 1 else { return }
                    selectedUsageSources.remove(source)
                } else {
                    selectedUsageSources.insert(source)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: source.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.displayName)
                        .font(.system(size: 12, weight: .bold))
                    Text(source.description)
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(isSelected ? BrutalTheme.accent.opacity(0.1) : Color(NSColor.controlBackgroundColor).opacity(0.5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(isSelected ? BrutalTheme.accent : Color.clear, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(selectedUsageSources.count == 1 && isSelected ? "At least one source must remain selected" : source.description)
    }

    private var presetSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                presetChip(nil, name: "All Data", icon: "square.stack.3d.up")

                ForEach(ExportFilterPresetStore.builtInPresets) { preset in
                    presetChip(preset.id, name: preset.name, icon: presetIcon(for: preset))
                }

                ForEach(filterPresetStore.userPresets) { preset in
                    presetChip(preset.id, name: preset.name, icon: "person.crop.circle", isUserPreset: true)
                }
            }
        }
    }

    private func presetChip(_ id: UUID?, name: String, icon: String, isUserPreset: Bool = false) -> some View {
        let isSelected = selectedPresetId == id

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedPresetId = id
                selectedUsageSources = id.flatMap { selectedId in
                    filterPresetStore.allPresets.first { $0.id == selectedId }?.resolvedUsageSources
                } ?? UsageSource.all
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))

                Text(verbatim: name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)

                if isUserPreset && isSelected {
                    Menu {
                        Button {
                            if let preset = filterPresetStore.userPresets.first(where: { $0.id == id }) {
                                editingPreset = preset
                            }
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }

                        Button {
                            if let preset = filterPresetStore.userPresets.first(where: { $0.id == id }) {
                                _ = filterPresetStore.duplicatePreset(preset)
                            }
                        } label: {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }

                        Divider()

                        Button(role: .destructive) {
                            if let id = id {
                                filterPresetStore.deletePreset(id: id)
                                selectedPresetId = nil
                            }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 16)
                }
            }
            .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? BrutalTheme.accent : Color(NSColor.controlBackgroundColor))
            )
        }
        .buttonStyle(.plain)
    }

    private func presetIcon(for preset: ExportFilterPreset) -> String {
        if !preset.timeRanges.isEmpty && preset.selectedWeekdays == WeekdaySelection.weekdays {
            return "briefcase"
        } else if preset.selectedWeekdays == WeekdaySelection.weekends {
            return "sun.max"
        } else if !preset.timeRanges.isEmpty {
            return "clock"
        } else if preset.minDurationSeconds != nil || preset.maxDurationSeconds != nil {
            return "timer"
        }
        return "line.3.horizontal.decrease.circle"
    }

    private func activeFiltersDisplay(_ preset: ExportFilterPreset) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(BrutalTheme.accent)

            Text(LocalizedStringKey(preset.filterSummary))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(BrutalTheme.textSecondary)

            Spacer()

            if let desc = preset.description {
                Text(verbatim: desc)
                    .font(.system(size: 10))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    private var selectedPreset: ExportFilterPreset? {
        guard let id = selectedPresetId else { return nil }
        return filterPresetStore.allPresets.first { $0.id == id }
    }

    // MARK: - App / Category Filtering

    private var appFilterRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "app.badge")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("Apps")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(selectedApps.isEmpty ? "All apps included" : "\(selectedApps.count) app\(selectedApps.count == 1 ? "" : "s") selected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(selectedApps.isEmpty ? BrutalTheme.textTertiary : BrutalTheme.accent)
            }

            Spacer()

            Button {
                showAppPicker = true
            } label: {
                Text(selectedApps.isEmpty ? "Filter" : "Edit")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(BrutalTheme.accent.opacity(0.1))
                    )
            }
            .buttonStyle(.plain)

            if !selectedApps.isEmpty {
                Button {
                    withAnimation { selectedApps.removeAll() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var categoryFilterRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("Categories")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(selectedCategories.isEmpty ? "All categories included" : "\(selectedCategories.count) categor\(selectedCategories.count == 1 ? "y" : "ies") selected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(selectedCategories.isEmpty ? BrutalTheme.textTertiary : BrutalTheme.accent)
            }

            Spacer()

            Button {
                showCategoryPicker = true
            } label: {
                Text(selectedCategories.isEmpty ? "Filter" : "Edit")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(BrutalTheme.accent.opacity(0.1))
                    )
            }
            .buttonStyle(.plain)

            if !selectedCategories.isEmpty {
                Button {
                    withAnimation { selectedCategories.removeAll() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var directFilterSummary: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(BrutalTheme.accent)

            if !selectedApps.isEmpty {
                Text(selectedAppSummary)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .lineLimit(1)
            }

            if !selectedApps.isEmpty && !selectedCategories.isEmpty {
                Text("·")
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            if !selectedCategories.isEmpty {
                Text(selectedCategories.prefix(3).joined(separator: ", ") + (selectedCategories.count > 3 ? " +\(selectedCategories.count - 3) more" : ""))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(BrutalTheme.accent.opacity(0.05))
        )
    }

    // MARK: - Format Selection

    private var formatSelectionSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Formats")
                        .geistSectionTitle()

                    Text("Select one or more")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible())
                ], spacing: 12) {
                    ForEach(ExportFormat.allCases) { format in
                        formatCard(format)
                    }
                }
            }
        }
    }

    private func formatCard(_ format: ExportFormat) -> some View {
        let isSelected = isFormatSelected(format)

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                toggleExportFormat(format)
            }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isSelected ? BrutalTheme.accent : BrutalTheme.accent.opacity(0.1))
                        .frame(width: 40, height: 40)

                    Image(systemName: format.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.accent)
                }

                VStack(spacing: 3) {
                    Text(format.displayName)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)

                    Text(format.description)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? BrutalTheme.accent.opacity(0.1) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Destination

    private var destinationSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Destination")
                        .geistSectionTitle()

                    Spacer()

                    Picker("Destination", selection: $selectedDeliveryKind) {
                        ForEach(ExportDeliveryKind.allCases) { kind in
                            Label(kind.displayName, systemImage: kind.systemImage).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                }

                if selectedDeliveryKind == .localFolder {
                    localFolderDestinationControls
                } else {
                    externalAPIDestinationControls
                }

                if selectedDeliveryKind == .externalAPI, hasExternalDeliverySensitiveSections {
                    sensitiveExternalDeliveryWarning
                }

                Divider().opacity(0.3)

                filenameTemplateFields
            }
        }
        .fileImporter(
            isPresented: $showDirectoryPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                var settings = ExportSettings.load()
                settings.setDefaultExportDirectory(url)
                exportDirectory = url
                selectedDeliveryKind = .localFolder
                ScreenTimeAutoSaveWriter.shared.requestWrite(delay: 1)
            }
        }
    }

    private var localFolderDestinationControls: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(BrutalTheme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: exportDirectory?.lastPathComponent ?? "time.md Exports")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineLimit(1)

                Text(verbatim: exportDirectoryDisplayPath)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if exportDirectory != nil {
                Button {
                    var settings = ExportSettings.load()
                    settings.setDefaultExportDirectory(nil)
                    exportDirectory = nil
                    selectedDeliveryKind = .localFolder
                    ScreenTimeAutoSaveWriter.shared.requestWrite(delay: 1)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Reset to default (~/Downloads/time.md Exports)")
            }

            Button {
                showDirectoryPicker = true
            } label: {
                Text("Choose…")
            }
            .buttonStyle(GeistSecondaryButtonStyle())
        }
    }

    private var externalAPIDestinationControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "network")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(BrutalTheme.accent)

                VStack(alignment: .leading, spacing: 4) {
                    Text("API Endpoint")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    TextField("https://api.example.com/timemd/exports", text: $apiDestination.endpointURLString)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                }

                Picker("Method", selection: $apiDestination.method) {
                    ForEach(ExternalAPIHTTPMethod.allCases) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 90)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BODY")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .tracking(0.5)
                    Picker("Body", selection: $apiDestination.bodyMode) {
                        ForEach(ExternalAPIBodyMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("AUTH")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .tracking(0.5)
                    Picker("Auth", selection: $apiDestination.authMode) {
                        ForEach(ExternalAPIAuthMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                if apiDestination.authMode == .apiKeyHeader {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("API KEY HEADER")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .tracking(0.5)
                        TextField("X-API-Key", text: $apiDestination.apiKeyHeaderName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                    .frame(width: 170)
                }

                Spacer()

                Stepper("Retries: \(apiDestination.retryCount)", value: $apiDestination.retryCount, in: 0...5)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 120)

                Stepper("Timeout: \(Int(apiDestination.timeoutSeconds))s", value: $apiDestination.timeoutSeconds, in: 5...120, step: 5)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 140)
            }

            if apiDestination.authMode.requiresSecret {
                HStack(spacing: 10) {
                    SecureField(apiHasSavedSecret ? "Paste a new secret to replace the saved one" : "Paste secret", text: $apiSecretInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))

                    Button("Save Secret") {
                        saveAPISecretFromField()
                    }
                    .buttonStyle(GeistSecondaryButtonStyle())
                    .disabled(apiSecretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if apiHasSavedSecret {
                        Button(role: .destructive) {
                            clearAPISecret()
                        } label: {
                            Text("Clear")
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(BrutalTheme.danger.opacity(0.85))
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: apiHasSavedSecret ? "lock.fill" : "lock.open")
                        .font(.system(size: 10, weight: .semibold))
                    Text(apiHasSavedSecret ? "Secret saved in Keychain. It is not stored in export settings." : "No secret saved yet. Exports will fail until a secret is saved or pasted before export.")
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(apiHasSavedSecret ? BrutalTheme.textTertiary : BrutalTheme.warning.opacity(0.9))
            }

            customAPIHeadersEditor

            HStack(spacing: 8) {
                Button {
                    saveAPIDestinationFromForm()
                } label: {
                    Text("Save API Destination")
                }
                .buttonStyle(GeistSecondaryButtonStyle())

                Button {
                    testAPIDestinationFromForm()
                } label: {
                    HStack(spacing: 6) {
                        if isTestingAPI {
                            ProgressView().scaleEffect(0.6)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(isTestingAPI ? "Testing…" : "Test Connection")
                    }
                }
                .buttonStyle(GeistSecondaryButtonStyle())
                .disabled(isTestingAPI)

                if let apiStatusMessage {
                    Text(verbatim: apiStatusMessage)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(apiStatusIsError ? BrutalTheme.danger : BrutalTheme.positive)
                        .lineLimit(2)
                }

                Spacer()
            }
        }
    }

    private var customAPIHeadersEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("CUSTOM HEADERS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)

                Spacer()

                Button {
                    apiDestination.customHeaders.append(ExternalAPIHeaderField())
                } label: {
                    Label("Add Header", systemImage: "plus")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundColor(BrutalTheme.accent)
            }

            if apiDestination.customHeaders.isEmpty {
                Text("Optional non-secret headers. Use the Auth controls for tokens so secrets stay in Keychain.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(BrutalTheme.textTertiary)
            } else {
                ForEach($apiDestination.customHeaders) { $header in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $header.isEnabled)
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                        TextField("Header-Name", text: $header.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                        TextField("Value", text: $header.value)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                        Button {
                            apiDestination.customHeaders.removeAll { $0.id == header.id }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(BrutalTheme.surfaceAlt.opacity(0.45))
        )
    }

    private var sensitiveExternalDeliveryWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(BrutalTheme.warning)
            Text("This export includes web history or input-tracking data. External API delivery sends that data off-device to the configured endpoint.")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(BrutalTheme.warning.opacity(0.95))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.warning.opacity(0.08))
        )
    }

    private static var defaultExportDirectoryURL: URL {
        let base = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("time.md Exports", isDirectory: true)
    }

    private var exportDirectoryDisplayPath: String {
        if let dir = exportDirectory {
            return dir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        return "~/Downloads/time.md Exports"
    }

    private var hasExternalDeliverySensitiveSections: Bool {
        sectionSelection.sections.contains { section in
            section.isWebBrowsing || section.isInputTracking || section == .rawSessions
        }
    }

    private func currentDeliveryDestination() throws -> ExportDeliveryDestination {
        switch selectedDeliveryKind {
        case .localFolder:
            return .localFolder(path: exportDirectory?.path)
        case .externalAPI:
            return .externalAPI(try apiDestination.validatingForSave())
        }
    }

    @discardableResult
    private func persistDeliveryDestination(saveSecretIfNeeded: Bool = false) throws -> ExportDeliveryDestination {
        let destination = try currentDeliveryDestination()
        var settings = ExportSettings.load()
        settings.setDeliveryDestination(destination)

        if saveSecretIfNeeded, case .externalAPI(let api) = destination {
            let secret = apiSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !secret.isEmpty {
                try KeychainExternalAPIExportCredentialStore().saveSecret(secret, credentialID: api.credentialID)
                apiSecretInput = ""
                apiHasSavedSecret = true
            }
        }

        return destination
    }

    private func saveAPIDestinationFromForm() {
        do {
            _ = try persistDeliveryDestination(saveSecretIfNeeded: true)
            apiStatusIsError = false
            apiStatusMessage = "Saved"
        } catch {
            apiStatusIsError = true
            apiStatusMessage = error.localizedDescription
        }
    }

    private func saveAPISecretFromField() {
        do {
            let secret = apiSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secret.isEmpty else { return }
            try KeychainExternalAPIExportCredentialStore().saveSecret(secret, credentialID: apiDestination.credentialID)
            apiSecretInput = ""
            apiHasSavedSecret = true
            apiStatusIsError = false
            apiStatusMessage = "Secret saved"
        } catch {
            apiStatusIsError = true
            apiStatusMessage = error.localizedDescription
        }
    }

    private func clearAPISecret() {
        do {
            try KeychainExternalAPIExportCredentialStore().deleteSecret(credentialID: apiDestination.credentialID)
            apiHasSavedSecret = false
            apiSecretInput = ""
            apiStatusIsError = false
            apiStatusMessage = "Secret cleared"
        } catch {
            apiStatusIsError = true
            apiStatusMessage = error.localizedDescription
        }
    }

    private func testAPIDestinationFromForm() {
        Task {
            isTestingAPI = true
            defer { isTestingAPI = false }
            do {
                guard case .externalAPI(let api) = try persistDeliveryDestination(saveSecretIfNeeded: true) else { return }
                let response = try await appEnvironment.exportCoordinator.testExternalAPIDestination(api)
                apiStatusIsError = false
                apiStatusMessage = "HTTP \(response.statusCode)"
            } catch {
                apiStatusIsError = true
                apiStatusMessage = error.localizedDescription
            }
        }
    }

    private var autoExportPreviewFilename: String {
        "\(ExportSettings.normalizedFilenameTemplate(autoExportFilenameTemplate, fallback: ExportSettings.defaultAutoSaveFilenameTemplate)).\(selectedFormat.fileExtension)"
    }

    private var manualExportPreviewSuffix: String {
        if selectedExportFormats.count == 1 {
            return "-YYYYMMDD-HHMMSS.\(selectedFormat.fileExtension)"
        }
        var extensions: [String] = []
        for format in selectedExportFormats where !extensions.contains(format.fileExtension) {
            extensions.append(format.fileExtension)
        }
        return "-YYYYMMDD-HHMMSS.\(extensions.joined(separator: ", "))"
    }

    private var filenameTemplateFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FILE NAMES")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(0.5)

            HStack(spacing: 12) {
                filenameTemplateField(
                    title: "Manual exports",
                    placeholder: ExportSettings.defaultExportFilenameTemplate,
                    text: $exportFilenameTemplate,
                    suffix: manualExportPreviewSuffix
                )

                filenameTemplateField(
                    title: "Live auto-export",
                    placeholder: ExportSettings.defaultAutoSaveFilenameTemplate,
                    text: $autoExportFilenameTemplate,
                    suffix: ".\(selectedFormat.fileExtension)"
                )
            }
        }
    }

    private func filenameTemplateField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        suffix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(0.5)

            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, weight: .medium, design: .monospaced))

            Text(verbatim: "Preview: \(ExportSettings.normalizedFilenameTemplate(text.wrappedValue, fallback: placeholder))\(suffix)")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Automation

    private var automationSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Automation")
                        .geistSectionTitle()

                    Spacer()

                    if let s = scheduleStore.schedule {
                        Toggle("", isOn: Binding(
                            get: { s.isEnabled },
                            set: { scheduleStore.setEnabled($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                }

                Text(automationDescription)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(BrutalTheme.textTertiary)

                liveAutoExportControls

                scheduleControls

                if let s = scheduleStore.schedule {
                    Divider().opacity(0.3)
                    scheduleSummary(s)
                }

                HStack(spacing: 8) {
                    Button {
                        saveOrUpdateSchedule()
                    } label: {
                        Text(scheduleStore.schedule == nil ? "Schedule This Export" : "Update Schedule")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(BrutalTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)

                    if scheduleStore.schedule != nil {
                        Button {
                            Task {
                                isRunningScheduleNow = true
                                await scheduleRunner.runNow()
                                isRunningScheduleNow = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isRunningScheduleNow {
                                    ProgressView().scaleEffect(0.6)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                Text("Run Now")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(BrutalTheme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(BrutalTheme.accent.opacity(0.1))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isRunningScheduleNow)

                        Spacer()

                        Button(role: .destructive) {
                            scheduleStore.clear()
                        } label: {
                            Text("Remove")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(BrutalTheme.danger.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var automationDescription: String {
        if selectedDeliveryKind == .externalAPI {
            return scheduleStore.schedule == nil
                ? "Manual and scheduled exports can post to the external API. Live Auto-Export remains local-file only and will not call your API."
                : "Scheduled exports use the current sources, sections, format, date range, and destination above. Live Auto-Export remains local-file only."
        }
        return scheduleStore.schedule == nil
            ? "Snapshot JSON is maintained automatically. Turn on Live Auto-Export to keep a formatted \(autoExportPreviewFilename) file updated in this destination."
            : "Scheduled exports use the current sources, sections, format, date range, and destination above. Updating this schedule also turns on Live Auto-Export."
    }

    private var liveAutoExportControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: isFormattedAutoExportEnabled ? "arrow.triangle.2.circlepath.circle.fill" : "pause.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isFormattedAutoExportEnabled ? BrutalTheme.accent : BrutalTheme.textTertiary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Auto-Export")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(BrutalTheme.textPrimary)

                    Text(isFormattedAutoExportEnabled
                         ? "Maintains \(autoExportPreviewFilename) locally with the selected format, sections, and date range."
                         : "Off. Existing auto-export files are left in place but will not be refreshed.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(2)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { isFormattedAutoExportEnabled },
                    set: { enabled in
                        isFormattedAutoExportEnabled = enabled
                        persistAutoSaveSettings(
                            forcePersist: true,
                            formattedAutoSaveEnabledOverride: enabled
                        )
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }

            if isFormattedAutoExportEnabled {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10, weight: .semibold))
                    Text(verbatim: "Auto-exporting \(sectionSelection.count) section\(sectionSelection.count == 1 ? "" : "s") · \(scheduleRange.displayName) · \(exportDirectoryDisplayPath)/\(autoExportPreviewFilename)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)

                if sectionSelection.sections.contains(where: { $0 == .inputRawKeystrokes || $0 == .inputRawMouseEvents }) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Extensive auto-exports can include raw input event rows and may create large files.")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(BrutalTheme.warning.opacity(0.9))
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(BrutalTheme.surfaceAlt.opacity(0.6))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(BrutalTheme.textTertiary.opacity(0.16), lineWidth: 1)
                )
        )
    }

    private var scheduleControls: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TIME")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)
                DatePicker("", selection: scheduleTimeBinding, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.field)
                    .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("DATE RANGE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)
                Picker("", selection: $scheduleRange) {
                    ForEach(scheduledRangeOptions) { range in
                        Text(range.displayName).tag(range)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            Spacer()
        }
    }

    private var scheduledRangeOptions: [RelativeDateRange] {
        [.yesterday, .today, .last7Days, .last30Days, .thisWeek, .lastWeek, .thisMonth, .lastMonth]
    }

    private var scheduleTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: scheduleHour, minute: scheduleMinute, second: 0, of: Date()) ?? Date()
            },
            set: { newValue in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                scheduleHour = comps.hour ?? 8
                scheduleMinute = comps.minute ?? 0
            }
        )
    }

    private func scheduleSummary(_ s: ExportSchedule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)
                Text(verbatim: "\(s.scheduleDescription) · \(s.relativeDateRange.displayName) · \(sourceSummary(s.resolvedUsageSources))")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
            }

            if let last = s.lastRunAt {
                let icon = (s.lastRunSuccess ?? false) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                let color: Color = (s.lastRunSuccess ?? false) ? BrutalTheme.positive : BrutalTheme.warning
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(color)
                    Text(verbatim: "Last run \(Self.lastRunFormatter.string(from: last))\(s.lastRunError.map { " — \($0)" } ?? "")")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(2)
                }
            } else {
                Text(verbatim: "No runs yet")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
    }

    private static let lastRunFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private func saveOrUpdateSchedule() {
        do {
            let deliveryDestination = try persistDeliveryDestination(saveSecretIfNeeded: true)
            let schedule = ExportSchedule(
                frequency: .daily,
                hour: scheduleHour,
                minute: scheduleMinute,
                format: selectedFormat,
                sections: sectionSelection,
                usageSources: selectedUsageSources,
                relativeDateRange: scheduleRange,
                outputPath: deliveryDestination.localFolderPath,
                deliveryDestination: deliveryDestination,
                isEnabled: true
            )
            scheduleStore.save(schedule)
            persistAutoSaveSettings(forceEnableFormattedAutoSave: true)
        } catch {
            errorMessage = error.localizedDescription
            withAnimation { showError = true }
        }
    }

    // MARK: - Export Summary

    private var exportSummarySection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: isExporting ? "arrow.triangle.2.circlepath" : "info.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isExporting ? BrutalTheme.accent : BrutalTheme.textTertiary)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(isExporting ? "Export in Progress" : "Ready to Export")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(BrutalTheme.textPrimary)

                        Text(LocalizedStringKey(exportDescription))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }

                    Spacer(minLength: 0)

                    Text(verbatim: selectedFormatSummary)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                                .fill(BrutalTheme.neutralSurface)
                        )
                }

                if isExporting {
                    ProgressView(value: exportProgress.fractionComplete)
                        .tint(BrutalTheme.accent)

                    Text(LocalizedStringKey(exportProgress.statusText))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                } else {
                    Text(selectedDeliveryKind == .externalAPI ? "Use the Export button in the sidebar to deliver this export to the configured API." : "Use the Export button in the sidebar to create the file.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
            }
        }
    }

    private var exportDescription: String {
        var parts: [String] = []

        let sectionCount = sectionSelection.count
        let formatCount = selectedExportFormats.count
        parts.append("Exports \(sectionCount) data section\(sectionCount == 1 ? "" : "s") as \(formatCount) file format\(formatCount == 1 ? "" : "s") for the selected date range")

        if let preset = selectedPreset, preset.hasFilters {
            parts.append("with \(preset.name.lowercased()) filter")
        }

        if selectedUsageSources != UsageSource.all {
            parts.append("using \(usageSourceSummary) sources")
        }

        if !selectedApps.isEmpty {
            parts.append("filtered to \(selectedApps.count) app\(selectedApps.count == 1 ? "" : "s")")
        }

        if !selectedCategories.isEmpty {
            parts.append("and \(selectedCategories.count) categor\(selectedCategories.count == 1 ? "y" : "ies")")
        }

        if selectedDeliveryKind == .externalAPI {
            parts.append("to the configured external API")
        }

        return parts.joined(separator: " ")
    }

    // MARK: - Status Section

    private var statusSection: some View {
        exportPanel {
            VStack(alignment: .leading, spacing: 12) {
                if showSuccess, !lastDeliveryResults.isEmpty {
                    let results = lastDeliveryResults
                    let title = results.count == 1
                        ? results[0].summaryTitle
                        : (results[0].kind == .externalAPI ? "\(results.count) Exports Delivered" : "\(results.count) Exports Complete")
                    let detail = results.count == 1
                        ? results[0].summaryDetail
                        : results.map(\.filename).joined(separator: ", ")
                    let localURLs = results.compactMap(\.localURL)

                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(BrutalTheme.positive)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: title)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Text(verbatim: detail)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(BrutalTheme.textTertiary)
                                .lineLimit(2)

                            if results[0].kind == .externalAPI, let endpoint = results[0].endpointURL {
                                Text(verbatim: endpoint.absoluteString)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundColor(BrutalTheme.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer()

                        if !localURLs.isEmpty {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting(localURLs)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Show")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundColor(BrutalTheme.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if showError {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(BrutalTheme.danger)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Export Failed")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Text(LocalizedStringKey(errorMessage))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(BrutalTheme.textTertiary)
                        }

                        Spacer()

                        Button {
                            withAnimation { showError = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(BrutalTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - App Picker Sheet

    private var selectedAppSummary: String {
        let names = Array(selectedApps).sorted(by: compareAppNames).prefix(3).map(appDisplayName)
        return names.joined(separator: ", ") + (selectedApps.count > 3 ? " +\(selectedApps.count - 3) more" : "")
    }

    private var sortedAvailableApps: [String] {
        availableApps.sorted(by: compareAppNames)
    }

    private var appPickerSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Select Apps")
                    .font(.system(size: 16, weight: .bold))

                Spacer()

                Button("Done") { showAppPicker = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding()

            Divider()

            HStack(spacing: 12) {
                Button("Select All") {
                    selectedApps = Set(availableApps)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(BrutalTheme.accent)

                Button("Clear All") {
                    selectedApps.removeAll()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(BrutalTheme.textTertiary)

                Spacer()

                Text("\(selectedApps.count) of \(availableApps.count) selected")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            List {
                ForEach(sortedAvailableApps, id: \.self) { app in
                    let isSelected = selectedApps.contains(app)
                    Button {
                        if isSelected {
                            selectedApps.remove(app)
                        } else {
                            selectedApps.insert(app)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary)

                            AppIconView(bundleID: app, size: 20)

                            Text(verbatim: appDisplayName(app))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(BrutalTheme.textPrimary)
                                .lineLimit(1)

                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 400, height: 500)
        .onAppear {
            AppIconProvider.shared.preload(bundleIDs: availableApps, size: 20, limit: availableApps.count)
        }
    }

    // MARK: - Category Picker Sheet

    private var categoryPickerSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Select Categories")
                    .font(.system(size: 16, weight: .bold))

                Spacer()

                Button("Done") { showCategoryPicker = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding()

            Divider()

            HStack(spacing: 12) {
                Button("Select All") {
                    selectedCategories = Set(availableCategories)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(BrutalTheme.accent)

                Button("Clear All") {
                    selectedCategories.removeAll()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(BrutalTheme.textTertiary)

                Spacer()

                Text("\(selectedCategories.count) of \(availableCategories.count) selected")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            List {
                ForEach(availableCategories, id: \.self) { category in
                    let isSelected = selectedCategories.contains(category)
                    Button {
                        if isSelected {
                            selectedCategories.remove(category)
                        } else {
                            selectedCategories.insert(category)
                        }
                    } label: {
                        HStack {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(isSelected ? BrutalTheme.accent : BrutalTheme.textTertiary)

                            Text(verbatim: category)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 400, height: 400)
    }

    // MARK: - Export Preview

    private var exportPreviewSheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "eye")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Preview")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(BrutalTheme.textPrimary)

                    Text("Expected \(selectedFormatDetail) output for the current export settings.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }

                Spacer()

                Button {
                    Task { await loadExportPreview() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Refresh")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingPreview)

                Button("Done") { showPreview = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding(18)

            Divider()

            if isLoadingPreview {
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(0.9)
                    Text("Preparing export preview…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let previewErrorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(BrutalTheme.danger)

                    Text("Preview Failed")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(BrutalTheme.textPrimary)

                    Text(verbatim: previewErrorMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)

                    Button("Try Again") {
                        Task { await loadExportPreview() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let exportPreview, !exportPreview.files.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Text("\(exportPreview.files.count) file\(exportPreview.files.count == 1 ? "" : "s")")
                            Text("•")
                            Text("\(sectionSelection.count) section\(sectionSelection.count == 1 ? "" : "s")")
                            Text("•")
                            Text(dateRangeLabel)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)

                        if !exportPreview.warnings.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Warnings")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(BrutalTheme.textPrimary)

                                ForEach(exportPreview.warnings, id: \.self) { warning in
                                    Text(verbatim: "• \(warning)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(BrutalTheme.textTertiary)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                                    .fill(BrutalTheme.warningMuted.opacity(0.72))
                            )
                        }

                        ForEach(exportPreview.files) { file in
                            exportPreviewFileCard(file)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(BrutalTheme.textTertiary)
                    Text("No preview data available")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 860, height: 640)
        .background(BrutalTheme.background)
    }

    private func exportPreviewFileCard(_ file: TimeMdExportPreviewFile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: selectedExportFormats.count == 1 ? selectedFormat.systemImage : "doc.text")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.accent)

                Text(verbatim: file.filename)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Text(verbatim: file.formatName)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)

                Button {
                    copyPreviewFileToClipboard(file)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedPreviewFileID == file.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(copiedPreviewFileID == file.id ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)

                Text(verbatim: file.sizeLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            if file.isTruncated {
                Text("Preview is showing the start and end of a \(file.originalSizeLabel) file. \(file.omittedSizeLabel) is omitted from the middle.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: file.content)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 260, maxHeight: 420)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surfaceAlt.opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border.opacity(0.8), lineWidth: BrutalTheme.borderWidth)
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .fill(BrutalTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
        )
    }

    private func presentExportPreview() {
        selectedExportPane = .run
        showPreview = true
        Task { await loadExportPreview() }
    }

    private func copyPreviewFileToClipboard(_ file: TimeMdExportPreviewFile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(file.content, forType: .string)

        copiedPreviewFileID = file.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if copiedPreviewFileID == file.id {
                copiedPreviewFileID = nil
            }
        }
    }

    private func loadExportPreview() async {
        isLoadingPreview = true
        previewErrorMessage = nil
        exportPreview = nil
        copiedPreviewFileID = nil

        do {
            let preview = try await appEnvironment.exportCoordinator.previewCombined(
                config: currentCombinedExportConfig(),
                formats: selectedExportFormats,
                filters: currentExportSnapshot(),
                settings: ExportSettings.load()
            )
            await MainActor.run {
                exportPreview = preview
            }
        } catch {
            await MainActor.run {
                previewErrorMessage = error.localizedDescription
            }
        }

        isLoadingPreview = false
    }

    // MARK: - Data Loading

    private func loadAvailableData() async {
        let trace = PerformanceTrace.begin("ExportsView.loadAvailableData")
        defer {
            PerformanceTrace.end("ExportsView.loadAvailableData", startedAt: trace)
        }

        do {
            let snapshot = filters.snapshot
            async let appsResult = appEnvironment.dataService.fetchTopApps(filters: snapshot, limit: 500)
            async let categoriesResult = appEnvironment.dataService.fetchTopCategories(filters: snapshot, limit: 100)

            let (apps, categories) = try await (appsResult, categoriesResult)
            await MainActor.run {
                availableApps = apps.map(\.appName)
                availableCategories = categories.map(\.category)
                AppIconProvider.shared.preload(bundleIDs: availableApps, size: 20, limit: availableApps.count)
            }
        } catch {
            print("Failed to load available data: \(error)")
        }
    }

    // MARK: - Export Logic

    private func currentExportSnapshot() -> FilterSnapshot {
        var snapshot = filters.snapshot

        // Apply custom date range
        snapshot.startDate = effectiveStartDate
        snapshot.endDate = effectiveEndDate

        // Apply preset filters
        if let preset = selectedPreset {
            preset.apply(to: &snapshot)
        }

        // Apply direct source/app/category filters
        snapshot.selectedUsageSources = selectedUsageSources
        if !selectedApps.isEmpty {
            snapshot.selectedApps = selectedApps
        }
        if !selectedCategories.isEmpty {
            snapshot.selectedCategories = selectedCategories
        }

        return snapshot
    }

    private func currentCombinedExportConfig() -> CombinedExportConfig {
        CombinedExportConfig(
            sections: sectionSelection,
            format: selectedFormat,
            filenameTemplate: ExportSettings.normalizedFilenameTemplate(
                exportFilenameTemplate,
                fallback: ExportSettings.defaultExportFilenameTemplate
            )
        )
    }

    private func performExport() async {
        isExporting = true
        showSuccess = false
        showError = false
        lastDeliveryResults = []
        exportProgress.reset()

        do {
            let destination = try persistDeliveryDestination(saveSecretIfNeeded: true)
            let coordinator = appEnvironment.exportCoordinator
            let settings = ExportSettings.load()

            let results = try await coordinator.deliverCombined(
                config: currentCombinedExportConfig(),
                formats: selectedExportFormats,
                filters: currentExportSnapshot(),
                settings: settings,
                destination: destination,
                progress: exportProgress
            )

            await MainActor.run {
                lastDeliveryResults = results
                withAnimation { showSuccess = true }
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                withAnimation { showError = true }
            }
        }

        isExporting = false
    }
}

// MARK: - Export Date Range Picker

struct ExportDateRangePicker: View {
    @Binding var startDate: Date
    @Binding var endDate: Date
    let onReset: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Export Date Range")
                    .font(.system(size: 14, weight: .semibold))

                Spacer()

                Button {
                    onReset()
                } label: {
                    Text("Reset")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("START DATE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)

                DatePicker(
                    "",
                    selection: $startDate,
                    in: ...endDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(BrutalTheme.accent)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("END DATE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)

                DatePicker(
                    "",
                    selection: $endDate,
                    in: startDate...,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(BrutalTheme.accent)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("QUICK SELECT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(0.5)

                HStack(spacing: 8) {
                    quickPresetButton("Today") {
                        let today = Calendar.current.startOfDay(for: .now)
                        startDate = today
                        endDate = .now
                    }

                    quickPresetButton("This Week") {
                        let calendar = Calendar.current
                        if let weekStart = calendar.dateInterval(of: .weekOfYear, for: .now)?.start {
                            startDate = weekStart
                        }
                        endDate = .now
                    }

                    quickPresetButton("This Month") {
                        let calendar = Calendar.current
                        if let monthStart = calendar.dateInterval(of: .month, for: .now)?.start {
                            startDate = monthStart
                        }
                        endDate = .now
                    }
                }

                HStack(spacing: 8) {
                    quickPresetButton("Last 7 Days") {
                        let calendar = Calendar.current
                        startDate = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)) ?? .now
                        endDate = .now
                    }

                    quickPresetButton("Last 30 Days") {
                        let calendar = Calendar.current
                        startDate = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: .now)) ?? .now
                        endDate = .now
                    }

                    quickPresetButton("This Year") {
                        let calendar = Calendar.current
                        if let yearStart = calendar.dateInterval(of: .year, for: .now)?.start {
                            startDate = yearStart
                        }
                        endDate = .now
                    }
                }
            }

            Divider()

            HStack {
                Spacer()

                Button {
                    onDone()
                } label: {
                    Text("Done")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(BrutalTheme.accent)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    private func quickPresetButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(BrutalTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(NSColor.controlBackgroundColor))
                )
        }
        .buttonStyle(.plain)
    }
}
