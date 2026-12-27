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
            if showsSteps { stepsGroup.transition(.opacity) }
            if isOn, connector.status != nil {
                copyGroup.transition(.opacity)
                if !apps.isEmpty { appsGroup.transition(.opacity) }
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: isOn)
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: showsSteps)
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: connector.status)
        .task(id: isOn) { await follow() }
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

    /// The relay's word while the page is open: often while an app is being connected, else now and then.
    private func follow() async {
        guard isOn else { return }
        while !Task.isCancelled {
            await connector.refreshStatus()
            try? await Task.sleep(for: showsSteps ? .seconds(4) : .seconds(30))
        }
    }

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
                    lineRow(connector.problem.map { ClaudeAccountWords.Line(title: "Not connected", detail: ClaudeAccountWords.words($0), trouble: true) }
                            ?? ClaudeAccountWords.line(connector.state, status: connector.status, now: context.date))
                }
                .accessibilityIdentifier("claude-account-status")
                if let waiting = connector.status?.waiting, waiting > 0 {
                    HITMenuRowLabel(ClaudeAccountWords.waiting(waiting), systemImage: "hourglass").hitRowPadding()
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
        let steps = ClaudeAccountWords.steps
        return HITGroup(ClaudeAccountWords.stepsTitle, footer: ClaudeAccountWords.stepsFooter) {
            HITMenuRow(steps[0].title, subtitle: steps[0].detail, systemImage: "1.circle", trailing: {
                button(copied == "address" ? "Copied" : ClaudeAccountWords.copyAddress, id: "claude-account-copy") {
                    guard let address = connector.status?.address else { return }
                    copy(address.absoluteString, as: "address")
                }
            })
            #if os(macOS)
            HITMenuRow(steps[1].title, subtitle: steps[1].detail, systemImage: "2.circle", trailing: { openButton })
            #else
            // Beside a button this long the words had a third of an iPhone's width.
            VStack(alignment: .leading, spacing: HITSpacing.s) {
                HITMenuRowLabel(steps[1].title, subtitle: steps[1].detail, systemImage: "2.circle").foregroundStyle(HITColor.text)
                openButton.padding(.leading, HITRowMetrics.iconColumn + HITSpacing.m)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
            #endif
            HITMenuRow(steps[2].title, subtitle: steps[2].detail, systemImage: "3.circle", trailing: {
                button(connector.code == nil ? ClaudeAccountWords.showCode : ClaudeAccountWords.newCode, id: "claude-account-code") {
                    work { await connector.makeCode() }
                }
                .disabled(isWorking)
            })
            if let code = connector.code { codeRow(code) }
        }
    }

    private var openButton: some View {
        button(ClaudeAccountWords.openConnectors, id: "claude-account-open") { openURL(ClaudeAccountWords.connectorsPage) }
    }

    private func codeRow(_ code: ConnectorCode) -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            HStack(alignment: .center, spacing: HITSpacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(code.code)
                        .font(.system(.title2, design: .monospaced, weight: .semibold))
                        .foregroundStyle(code.expiresAt > context.date ? HITColor.text : Theme.secondaryText)
                        .textSelection(.enabled)
                        .accessibilityLabel(code.code.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("claude-account-code-text")
                    Text(ClaudeAccountWords.codeLeft(code, relay: connector.status?.address.host(), now: context.date))
                        .font(HITType.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: HITSpacing.s)
                button(copied == "code" ? "Copied" : "Copy", id: "claude-account-code-copy") { copy(code.code, as: "code") }
            }
            .padding(.leading, HITRowMetrics.iconColumn + HITSpacing.m)
        }
        .hitRowPadding()
    }

    private func button(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(HITButtonStyle(.secondary, size: .small))
            .fixedSize()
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
