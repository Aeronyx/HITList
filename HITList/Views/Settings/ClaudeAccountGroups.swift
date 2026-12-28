import SwiftUI
import HITListCore

/// Settings → Claude → Claude Account (round 42, brief 223): HITList as a connector of the person's Claude account, for Duet,
/// claude.ai and Claude's phone apps. Shown where this device has a relay (Settings → Stream Ring). Off, it is one switch. On:
/// how it stands, the three steps until an app has signed in, the apps that have, the copy for while the devices sleep, and
/// Disconnect.
struct ClaudeAccountGroups: View {
    let connector: ClaudeAccountConnector
    let rule: ClaudeAccessRule

    @State private var isOn: Bool
    @State private var keepsCopy: Bool
    @State private var addsAnother = false
    @State private var asksDisconnect = false
    @State private var copied: String?
    @State private var isWorking = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(connector: ClaudeAccountConnector, rule: ClaudeAccessRule) {
        self.connector = connector
        self.rule = rule
        _isOn = State(initialValue: connector.settings.isAccountOn)
        _keepsCopy = State(initialValue: connector.settings.keepsAccountCopy)
    }

    private var apps: [ConnectorStatus.App] { connector.status?.apps ?? [] }
    private var showsSteps: Bool { isOn && connector.status != nil && (apps.isEmpty || addsAnother) }

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.xl) {
            mainGroup
            if showsSteps, apps.isEmpty { stepsGroup.transition(.opacity) }
            if isOn, connector.status != nil {
                copyGroup.transition(.opacity)
                if !apps.isEmpty { appsGroup.transition(.opacity) }
                // Under the row that asks for them: above it they pushed that row away from the finger on it.
                if showsSteps, !apps.isEmpty { stepsGroup.transition(.opacity) }
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: isOn)
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: showsSteps)
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: connector.status)
        .task(id: Following(isOn: isOn, hasCode: connector.code != nil, isLookedAt: isLookedAt)) {
            if isOn { await connector.follow(isLookedAt: isLookedAt) }
        }
        .onChange(of: apps.count) { old, new in
            // The app that was being connected has signed in: the steps and the code have done their work.
            if new > old {
                addsAnother = false
                connector.forgetCode()
            }
        }
        .onDisappear { connector.forgetCode() }
        .alert(ClaudeAccountWords.disconnectQuestion, isPresented: $asksDisconnect) {
            Button(ClaudeAccountWords.disconnect, role: .destructive) { work { await connector.disconnectApps() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ClaudeAccountWords.disconnectMessage)
        }
    }

    /// What the relay is asked by (`follow`): each change asks at once.
    private struct Following: Equatable {
        var isOn: Bool
        var hasCode: Bool
        var isLookedAt: Bool
    }

    #if os(macOS)
    @Environment(\.appearsActive) private var isLookedAt
    #else
    @Environment(\.scenePhase) private var scenePhase
    private var isLookedAt: Bool { scenePhase == .active }
    #endif

    // MARK: The switch and how it stands

    private var mainGroup: some View {
        HITGroup(ClaudeAccountWords.title, footer: ClaudeAccountWords.footer(device: ClaudeAccountWords.deviceName(StreamInbox.platformName))) {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                isOn = on
                connector.setOn(on)
            })) {
                HITMenuRowLabel(ClaudeAccountWords.switchTitle, subtitle: ClaudeAccountWords.switchSubtitle, systemImage: "bubble.left.and.text.bubble.right")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("claude-account")
            if isOn {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    lineRow(ClaudeAccountWords.line(connector.state, status: connector.status, problem: connector.problem, now: context.date))
                }
                .accessibilityIdentifier("claude-account-status")
                if let waiting = connector.status?.waiting, waiting > 0 {
                    lineRow(ClaudeAccountWords.Line(title: ClaudeAccountWords.waiting(waiting, isReady: connector.state == .ready)))
                }
                ForEach(connector.status?.differing(from: ClaudeAccountWords.sees(rule), on: connector.thisDevice) ?? [], id: \.device) { device in
                    lineRow(ClaudeAccountWords.differs(device))
                }
            }
        }
    }

    private func lineRow(_ line: ClaudeAccountWords.Line) -> some View {
        HITMenuRowLabel(line.title, subtitle: line.detail, systemImage: line.trouble ? "exclamationmark.triangle.fill" : line.detail == nil ? "hourglass" : "checkmark.circle.fill",
                        iconTint: line.trouble ? HITColor.dueTomorrow : line.detail == nil ? Theme.secondaryText : HITColor.dueToday)
            .foregroundStyle(HITColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
            .accessibilityElement(children: .combine)
    }

    // MARK: The steps

    private var stepsGroup: some View {
        HITGroup(ClaudeAccountWords.stepsTitle, footer: ClaudeAccountWords.stepsFooter) {
            stepRow(0) {
                button(copied == "address" ? "Copied" : ClaudeAccountWords.copyAddress, spoken: copied == "address" ? nil : ClaudeAccountWords.steps[0].title, id: "claude-account-copy") {
                    guard let address = connector.status?.address else { return }
                    copy(address.absoluteString, as: "address")
                }
            }
            stepRow(1) {
                button(ClaudeAccountWords.openConnectors, id: "claude-account-open") { openURL(ClaudeAccountWords.connectorsPage) }
            }
            stepRow(2) {
                button(connector.code == nil ? ClaudeAccountWords.showCode : ClaudeAccountWords.newCode, id: "claude-account-code") {
                    work { await connector.makeCode() }
                }
                .disabled(isWorking)
            }
            if let code = connector.code { codeRow(code) }
            if let failure = connector.failure, failure.asked == .code { lineRow(ClaudeAccountWords.line(failure)) }
        }
    }

    /// A step's words and its button beside them; under them at the accessibility text sizes, where beside it they had room for a letter in
    /// each line, and the second's on an iPhone, whose button is long.
    @ViewBuilder
    private func stepRow(_ index: Int, @ViewBuilder button: () -> some View) -> some View {
        let step = ClaudeAccountWords.steps[index], image = "\(index + 1).circle"
        #if os(macOS)
        let isUnder = false
        #else
        let isUnder = index == 1 || typeSize.isAccessibilitySize
        #endif
        if isUnder {
            VStack(alignment: .leading, spacing: HITSpacing.s) {
                HITMenuRowLabel(step.title, subtitle: step.detail, systemImage: image).foregroundStyle(HITColor.text)
                button().padding(.leading, HITRowMetrics.iconColumn + HITSpacing.m)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
        } else {
            HITMenuRow(step.title, subtitle: step.detail, systemImage: image, trailing: button)
        }
    }

    private func codeRow(_ code: ConnectorCode) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: HITSpacing.s))
            : AnyLayout(HStackLayout(alignment: .center, spacing: HITSpacing.m))
        return TimelineView(.periodic(from: .now, by: 15)) { context in
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    // One line, whatever the text's size: half a code in the next is read as another.
                    Text(code.code)
                        .font(.system(.title2, design: .monospaced, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(code.expiresAt > context.date ? HITColor.text : Theme.secondaryText)
                        .textSelection(.enabled)
                        .accessibilityLabel(code.code.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("claude-account-code-text")
                    Text(ClaudeAccountWords.codeLeft(code, relay: connector.status?.address.host(), now: context.date))
                        .font(HITType.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: HITSpacing.s) }
                button(copied == "code" ? "Copied" : "Copy", spoken: copied == "code" ? nil : "Copy the code", id: "claude-account-code-copy") { copy(code.code, as: "code") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, HITRowMetrics.iconColumn + HITSpacing.m)
        }
        .hitRowPadding()
    }

    /// `spoken`: what VoiceOver says of it, where two of one name are on the page.
    private func button(_ title: String, spoken: String? = nil, id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(HITButtonStyle(.secondary, size: .small))
            .fixedSize()
            // Its capsule is as tall at every size: past this the words stood out of it.
            .dynamicTypeSize(...HITType.controlSizeCap)
            .accessibilityLabel(spoken ?? title)
            .accessibilityIdentifier(id)
    }

    // MARK: The copy, the apps

    private var copyGroup: some View {
        HITGroup(footer: ClaudeAccountWords.copyFooter(rule: rule)) {
            Toggle(isOn: Binding(get: { keepsCopy }, set: { keeps in
                keepsCopy = keeps
                connector.setKeepsCopy(keeps)
            })) {
                HITMenuRowLabel(ClaudeAccountWords.copyTitle, subtitle: ClaudeAccountWords.copySubtitle, systemImage: "moon.zzz")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .accessibilityIdentifier("claude-account-keeps-copy")
        }
    }

    private var appsGroup: some View {
        HITGroup {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.offset) { _, app in
                        HITMenuRowLabel(app.name, subtitle: ClaudeAccountWords.appDetail(app, now: context.date), systemImage: "sparkles")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .hitRowPadding()
                    }
                }
            }
            HITMenuRow(ClaudeAccountWords.addAnother, systemImage: "plus.circle", accessory: .expand(isExpanded: addsAnother)) { addsAnother.toggle() }
                .accessibilityIdentifier("claude-account-another")
            HITMenuRow(ClaudeAccountWords.disconnect, subtitle: ClaudeAccountWords.disconnectSubtitle, systemImage: "xmark.circle",
                       role: .destructive, accessory: .none) { asksDisconnect = true }
                .disabled(isWorking)
                .accessibilityIdentifier("claude-account-disconnect")
            if let failure = connector.failure, failure.asked == .disconnect { lineRow(ClaudeAccountWords.line(failure)) }
        }
    }

    // MARK: Helpers

    private func work(_ body: @escaping () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            await body()
            isWorking = false
        }
    }

    private func copy(_ text: String, as id: String) {
        Diagnostics.copy(text)
        withAnimation { copied = id }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == id { withAnimation { copied = nil } }
        }
    }
}
