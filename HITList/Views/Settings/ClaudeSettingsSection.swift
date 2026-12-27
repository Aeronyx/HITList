import SwiftUI
import SwiftData
import HITListCore

/// Settings → Claude (briefs 43, 49). Off by default, it is one switch, "Claude integration", and one
/// sentence of what it does. Turning it on asks first, saying what Claude will see and do
/// (`ClaudeIntegration.confirmation`). Only while it is on do the rest appear (`ClaudeIntegration.parts`):
/// which tasks Claude sees, Copy for Claude, and on the Mac the setup snippets for Claude Desktop and Claude
/// Code, Test connection and the steps for Claude Duet. On the Mac the switch also opens and closes the connector's port.
struct ClaudeSettingsSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let settings: ClaudeSettings
    /// The tests' connector; the app's own, on a device that has a relay, otherwise.
    private let given: ClaudeAccountConnector?

    @State private var toggle: ClaudeIntegration.Switch
    @State private var mode: ClaudeAccessRule.Mode
    @State private var hiddenLabel: String
    @State private var sharedLabel: String
    /// The label's name as it is being typed. What Claude sees follows once it is whole (`keepLabel`): "privat" hides nothing, and
    /// whoever asked at that moment was told everything.
    @State private var typedLabel: String
    @FocusState private var isTypingLabel: Bool
    /// How long a name has to stand to be taken for whole.
    private let labelRests: Duration
    @State private var counts: (visible: Int, total: Int)?
    @State private var exportText = ""
    @State private var copied: String?
    @State private var testState: TestState = .idle
    @State private var mayOrganize: Bool

    enum TestState: Equatable {
        case idle, running
        case done(String, ok: Bool)
    }

    init(settings: ClaudeSettings = ClaudeSettings(), connector: ClaudeAccountConnector? = nil, labelRests: Duration = .seconds(2)) {
        self.settings = settings
        self.labelRests = labelRests
        given = connector
        let rule = settings.rule
        _toggle = State(initialValue: ClaudeIntegration.Switch(isOn: settings.isAllowed))
        _mode = State(initialValue: rule.mode)
        _hiddenLabel = State(initialValue: rule.hiddenLabel)
        _sharedLabel = State(initialValue: rule.sharedLabel)
        _typedLabel = State(initialValue: rule.ruleLabel)
        _mayOrganize = State(initialValue: settings.mayOrganize)
    }

    private var rule: ClaudeAccessRule {
        ClaudeAccessRule(mode: mode, hiddenLabel: hiddenLabel, sharedLabel: sharedLabel)
    }

    #if os(macOS)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    /// The Claude account's connector, where this device has the relay it goes through.
    private var connector: ClaudeAccountConnector? { given ?? (StreamInbox.shared?.isConnected == true ? ClaudeAccountConnector.shared : nil) }
    private var hasRelay: Bool { connector != nil }

    private var parts: [ClaudeIntegration.Part] { ClaudeIntegration.parts(enabled: toggle.isOn, mac: Self.isMac, relay: hasRelay) }

    var body: some View {
        let parts = parts
        let question = ClaudeIntegration.confirmation(rule: rule, mac: Self.isMac, account: hasRelay && settings.isAccountOn)
        VStack(alignment: .leading, spacing: HITSpacing.xl) {
            masterGroup
            if parts.contains(.privacy) { accessGroup.transition(.opacity) }
            if parts.contains(.permission) { permissionGroup.transition(.opacity) }
            if parts.contains(.account), let connector {
                ClaudeAccountGroups(connector: connector, rule: rule).transition(.opacity)
            }
            if parts.contains(.export) { exportGroup.transition(.opacity) }
            #if os(macOS)
            if parts.contains(.setup) { setupGroups.transition(.opacity) }
            if parts.contains(.test) { testGroup.transition(.opacity) }
            if parts.contains(.duet) { duetGroup.transition(.opacity) }
            #endif
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: toggle.isOn)
        .onAppear { if toggle.isOn { refresh() } }
        .onChange(of: rule) { _, new in goBy(new) }
        .onChange(of: mode) { old, _ in
            keepLabel(of: old)
            typedLabel = rule.ruleLabel
        }
        .onChange(of: isTypingLabel) { _, isTyping in
            guard !isTyping else { return }
            keepLabel(of: mode)
            typedLabel = rule.ruleLabel
        }
        .onDisappear {
            // Left in the middle of it: what stands in the field is meant.
            let before = rule
            keepLabel(of: mode)
            if rule != before { goBy(rule) }
        }
        .onChange(of: toggle.isOn) { _, on in
            settings.isAllowed = on
            ClaudeConnector.shared.refresh()
            connector?.refresh()
            testState = .idle
            if on { refresh() } else { exportText = ""; counts = nil }
        }
        .alert(question.title, isPresented: Binding(get: { toggle.isAsking }, set: { if !$0 { toggle.cancel() } })) {
            Button(question.confirm) { toggle.confirm() }
            Button("Cancel", role: .cancel) { toggle.cancel() }
        } message: {
            Text(question.message)
        }
    }

    // MARK: The switch

    /// No header: the page's title says Claude.
    private var masterGroup: some View {
        HITGroup {
            Toggle(isOn: Binding(get: { toggle.isOn }, set: { toggle.request($0) })) {
                HITMenuRowLabel(ClaudeIntegration.switchTitle, subtitle: ClaudeIntegration.summary(mac: Self.isMac, relay: hasRelay),
                                systemImage: "sparkles")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("claude-allow")
        }
    }

    // MARK: Access

    private var accessGroup: some View {
        HITGroup("What Claude Sees", footer: ClaudeIntegration.accessFooter(rule: rule, mac: Self.isMac, relay: hasRelay)) {
            VStack(alignment: .leading, spacing: HITSpacing.s) {
                HITMenuRowLabel("Claude sees", systemImage: "eye")
                    .foregroundStyle(HITColor.text)
                HITSegmented(selection: $mode, segments: ClaudeIntegration.modeChoices(for: rule).map {
                    HITSegment($0.mode, $0.title)
                })
                // The full wording fits an iPhone's width at a slightly smaller size rather than truncating.
                .minimumScaleFactor(0.75)
                .accessibilityIdentifier("claude-mode")
            }
            .hitRowPadding()
            HITMenuRow(mode == .allExceptHidden ? "Hidden label" : "Shared label", systemImage: "tag", trailing: {
                HStack(spacing: 2) {
                    Text("@").foregroundStyle(Theme.secondaryText)
                    TextField("label", text: $typedLabel)
                        .focused($isTypingLabel)
                        .onSubmit { keepLabel(of: mode) }
                        .task(id: typedLabel) {
                            try? await Task.sleep(for: labelRests)
                            if !Task.isCancelled { keepLabel(of: mode) }
                        }
                        .textFieldStyle(.plain)
                        .font(HITType.body)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("claude-label")
                }
            })
            HITMenuRow("Visible now", systemImage: "checklist",
                       value: counts.map { "\($0.visible) of \($0.total) open tasks" } ?? "…")
        }
    }

    // MARK: What Claude may do

    private var permissionGroup: some View {
        HITGroup(ClaudeAccountWords.organizeGroup, footer: ClaudeAccountWords.organizeFooter) {
            Toggle(isOn: Binding(get: { mayOrganize }, set: { may in
                mayOrganize = may
                settings.mayOrganize = may
                connector?.ruleChanged()
            })) {
                HITMenuRowLabel(ClaudeAccountWords.organizeTitle, subtitle: ClaudeAccountWords.organizeSubtitle, systemImage: "folder.badge.gearshape")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("claude-organize")
        }
    }

    // MARK: Export

    private var exportGroup: some View {
        HITGroup("Copy for any AI", footer: "The tasks Claude can see, as JSON with a short note on how to read it. Paste it into a chat with Claude or any other assistant.") {
            HITMenuRow("Copy for Claude", systemImage: "doc.on.clipboard", value: copied == "export" ? "Copied" : nil,
                       accessory: .none) {
                copy(exportText, as: "export", privately: true)
            }
            .accessibilityIdentifier("claude-copy-export")
            ShareLink(item: exportText, subject: Text("HITList tasks"), preview: SharePreview("HITList tasks")) {
                HITMenuRowLabel("Share…", systemImage: "square.and.arrow.up")
                    .foregroundStyle(HITColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hitRowPadding()
            .disabled(exportText.isEmpty)
        }
    }

    // MARK: Setup (Mac)

    #if os(macOS)
    private var helperPath: String { ClaudeSetup.helperURL.path }

    @ViewBuilder
    private var setupGroups: some View {
        let desktop = ClaudeSetup.desktopConfig(helperPath: helperPath, storeSuffix: settings.storeSuffix)
        let code = ClaudeSetup.claudeCodeCommand(helperPath: helperPath, storeSuffix: settings.storeSuffix)
        HITGroup("Claude Desktop", footer: "Claude → Settings → Developer → Edit Config opens \(ClaudeSetup.desktopConfigPath). Paste this in (or add the \"hitlist\" entry to the mcpServers you have), save, then quit and reopen Claude.") {
            snippet(desktop, id: "desktop")
        }
        HITGroup("Claude Code", footer: "Run this once in Terminal; every Claude Code session then has HITList's tools. `claude mcp list` shows it.") {
            snippet(code, id: "code")
        }
    }

    private var testGroup: some View {
        HITGroup(footer: "Asks HITList through the same door Claude Desktop and Claude Code use, as they would. HITList answers them while it is open.") {
            HITMenuRow("Test connection", systemImage: "bolt.horizontal", accessory: .none, action: runTest)
                .disabled(testState == .running)
                .accessibilityIdentifier("claude-test")
            if case .done(let message, let ok) = testState {
                HITMenuRowLabel(message, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                iconTint: ok ? HITColor.dueToday : HITColor.danger)
                    .hitRowPadding()
            } else if testState == .running {
                HITMenuRowLabel("Asking HITList…", systemImage: "hourglass").hitRowPadding()
            }
        }
    }

    // MARK: Claude Duet (Mac)

    private var duetGroup: some View {
        HITGroup("Claude Duet", footer: ClaudeIntegration.duetFooter(rule: rule)) {
            ForEach(Array(ClaudeIntegration.duetSteps.enumerated()), id: \.offset) { index, step in
                HITMenuRow(step.title, subtitle: step.detail, systemImage: "\(index + 1).circle", trailing: {
                    if index == 0 {
                        Button("Open Shortcuts") { openURL(ClaudeIntegration.shortcutsURL) }
                            .buttonStyle(HITButtonStyle(.secondary, size: .small))
                            .fixedSize()
                            .accessibilityIdentifier("claude-open-shortcuts")
                    }
                })
            }
        }
    }

    private func snippet(_ text: String, id: String) -> some View {
        HStack(alignment: .top, spacing: HITSpacing.m) {
            Text(text)
                .font(HITType.monoCaption)
                .foregroundStyle(HITColor.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(copied == id ? "Copied" : "Copy") { copy(text, as: id) }
                .buttonStyle(HITButtonStyle(.secondary, size: .small))
                .accessibilityIdentifier("claude-copy-\(id)")
        }
        .hitRowPadding()
    }

    private func runTest() {
        guard toggle.isOn else {
            testState = .done("Turn on Claude integration first.", ok: false)
            return
        }
        ClaudeConnector.shared.refresh()
        if case .failed(let why) = ClaudeConnector.shared.status {
            testState = .done(why, ok: false)
            return
        }
        guard FileManager.default.isExecutableFile(atPath: helperPath) else {
            testState = .done("The helper is missing from HITList.app. Reinstall HITList from TestFlight.", ok: false)
            return
        }
        testState = .running
        let bridge = ClaudeHelperBridge.live(groupID: AppGroup.id, storeSuffix: settings.storeSuffix)
        Task {
            // Off the main thread: the main run loop is the one that answers.
            let result = await Task.detached { bridge.call(ClaudeTools.listTasks, ["limit": 1]) }.value
            let total = (try? JSONValue.decode(Data(result.text.utf8)))?["total"]?.intValue
            testState = result.isError
                ? .done(result.text, ok: false)
                : .done("Connected. Claude can see \(total ?? 0) open task\(total == 1 ? "" : "s").", ok: true)
        }
    }
    #endif

    // MARK: Helpers

    /// `privately`: the tasks themselves leave an iPhone's pasteboard after ten minutes and stay off the Mac's clipboard
    /// histories; Universal Clipboard still carries them (brief 200).
    private func copy(_ text: String, as id: String, privately: Bool = false) {
        if privately {
            Diagnostics.copyPrivately(text, to: .general)
        } else {
            Diagnostics.copy(text)
        }
        withAnimation { copied = id }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == id { withAnimation { copied = nil } }
        }
    }

    /// What was typed is the label's name from now on. An empty field is no name, and the label stays what it was.
    private func keepLabel(of mode: ClaudeAccessRule.Mode) {
        let name = ClaudeAccessRule.normalized(typedLabel, fallback: "")
        guard !name.isEmpty else { return }
        if mode == .allExceptHidden { hiddenLabel = name } else { sharedLabel = name }
    }

    /// What Claude sees from now on.
    private func goBy(_ rule: ClaudeAccessRule) {
        settings.rule = rule
        refresh()
        connector?.ruleChanged()
    }

    /// The counts and the export text for the current rule.
    private func refresh() {
        let handler = ClaudeToolHandler(context: context, rule: rule)
        let open = ((try? context.fetch(FetchDescriptor<TaskItem>())) ?? []).filter { !$0.isCompleted && $0.parent == nil }
        counts = (open.filter(handler.isVisible).count, open.count)
        exportText = (try? ClaudeExport.text(from: context, rule: rule)) ?? ""
    }
}
