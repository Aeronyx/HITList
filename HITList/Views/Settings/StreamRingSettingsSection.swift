import SwiftUI
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Settings → Stream Ring (brief 176): what George says to his Stream ring lands in HITList, phone in pocket, through a
/// relay of his own (`relay/stream-inbox`). Not connected: one sentence, the inbox link with Paste, and Connect (which
/// asks the relay before it says yes). Connected: the status line, Check now, Send a test capture, Reconnect Stream…
/// when Stream's connection is ending or has ended, the "starts with Task" rule, and Disconnect. Behind the
/// troubleshooting gesture: what the relay last heard from Stream and this device's id. Each device connects on its own.
struct StreamRingSettingsSection: View {
    /// The tests' inbox; the app's own (`StreamInbox.shared`) otherwise.
    private let given: StreamInbox?
    private var inbox: StreamInbox? { given ?? StreamInbox.shared }

    @State private var linkText = ""
    /// What the Paste button last put in the field, to take the inbox link off the pasteboard after Connect (brief 200).
    @State private var pasted: PastedText?
    @State private var connecting = false
    @State private var connectProblem: String?
    @State private var working: Work?
    @State private var actionProblem: String?
    @State private var ruleProblem: String?
    @State private var askingDisconnect = false
    @AppStorage(SyncEngineSwitch.revealedKey, store: AppGroup.defaults) private var revealed = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Work: Equatable { case checking, testing, linking, rule }

    init(inbox: StreamInbox? = nil) {
        given = inbox
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.xl) {
            if let inbox, inbox.isConnected {
                connectedGroups(inbox)
            } else {
                notConnectedGroup
            }
            if Troubleshooting.isShown(revealed: revealed) {
                troubleshootingGroup
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: inbox?.isConnected)
        .task { await inbox?.refreshStatus() }
        .alert(StreamRingWords.disconnectQuestion, isPresented: $askingDisconnect) {
            Button(StreamRingWords.disconnect, role: .destructive) { inbox?.disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(StreamRingWords.disconnectMessage)
        }
    }

    // MARK: Not connected

    private var notConnectedGroup: some View {
        HITGroup {
            HITMenuRowLabel(StreamRingWords.intro, systemImage: "waveform")
                .foregroundStyle(HITColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hitRowPadding()
            HStack(spacing: HITSpacing.s) {
                HITField(StreamRingWords.linkPlaceholder, text: $linkText, systemImage: "link")
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .accessibilityIdentifier("stream-ring-link")
                PasteButton(payloadType: String.self) { strings in
                    guard let first = strings.first else { return }
                    linkText = first.trimmingCharacters(in: .whitespacesAndNewlines)
                    pasted = PastedText(text: first, changeCount: Self.pasteboardChangeCount)
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
                .accessibilityIdentifier("stream-ring-paste")
            }
            .hitRowPadding()
            HITMenuRow(connecting ? StreamRingWords.connecting : StreamRingWords.connect, systemImage: "arrow.right.circle",
                       accessory: .none, action: connect)
                .disabled(connecting || linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || inbox == nil)
                .accessibilityIdentifier("stream-ring-connect")
            if let connectProblem {
                problemRow(connectProblem)
                    .accessibilityIdentifier("stream-ring-connect-problem")
            }
        }
    }

    private func connect() {
        guard let inbox, !connecting else { return }
        connecting = true
        connectProblem = nil
        let text = linkText
        Task {
            let problem = await inbox.connect(linkText: text)
            connecting = false
            connectProblem = problem?.words
            if problem == nil {
                linkText = ""
                // The key is on this device's Keychain now: the link leaves the pasteboard, so Universal Clipboard and
                // clipboard histories don't keep it, but only while the pasteboard still holds what Paste put here.
                if let link = InboxLink(text) { Self.clearPasted(pasted, after: link) }
                pasted = nil
            }
        }
    }

    // The general pasteboard's change count and clearing; its contents are never read here (no system paste notice).
    #if os(iOS)
    private static var pasteboardChangeCount: Int { UIPasteboard.general.changeCount }
    private static func clearPasted(_ pasted: PastedText?, after link: InboxLink) {
        pasted?.clearIfStillHeld(after: link, in: .general)
    }
    #else
    private static var pasteboardChangeCount: Int { NSPasteboard.general.changeCount }
    private static func clearPasted(_ pasted: PastedText?, after link: InboxLink) {
        pasted?.clearIfStillHeld(after: link, in: .general)
    }
    #endif

    // MARK: Connected

    @ViewBuilder
    private func connectedGroups(_ inbox: StreamInbox) -> some View {
        let action = inbox.relayStatus?.streamAction(now: .now) ?? .none
        HITGroup(footer: StreamRingWords.chatTip) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                statusRow(inbox, now: context.date)
            }
            HITMenuRow(StreamRingWords.checkNow, systemImage: "arrow.clockwise",
                       value: working == .checking ? StreamRingWords.checking : nil, accessory: .none) {
                run(.checking) { await inbox.check(.checkNow).problem }
            }
            .disabled(working != nil)
            .accessibilityIdentifier("stream-ring-check")
            HITMenuRow(StreamRingWords.sendTest, subtitle: StreamRingWords.sendTestSubtitle, systemImage: "paperplane",
                       value: working == .testing ? StreamRingWords.sending : nil, accessory: .none) {
                run(.testing) { await inbox.sendTest() }
            }
            .disabled(working != nil)
            .accessibilityIdentifier("stream-ring-test")
            if action != .none {
                HITMenuRow(StreamRingWords.streamActionTitle(action),
                           subtitle: StreamRingWords.streamActionSubtitle(action, stream: inbox.relayStatus?.stream, now: .now),
                           systemImage: "arrow.triangle.2.circlepath", accessory: .none) {
                    run(.linking) {
                        switch await inbox.streamConnectLink() {
                        case .success(let url):
                            openURL(url)
                            return nil
                        case .failure(let problem):
                            return problem
                        }
                    }
                }
                .disabled(working != nil)
                .accessibilityIdentifier("stream-ring-reconnect")
            }
            if let actionProblem {
                problemRow(actionProblem)
            }
        }
        HITGroup(footer: StreamRingWords.onlyTaskFooter) {
            // The rule and its words are the relay's, for every device: each switch writes there and shows what the
            // relay keeps.
            Toggle(isOn: Binding(get: { inbox.onlyStartingWithTask }, set: { on in
                run(.rule) { await inbox.setOnlyStartingWithTask(on) }
            })) {
                HITMenuRowLabel(StreamRingWords.onlyStarting(inbox.chosenWakeWords), systemImage: "text.quote")
            }
            .toggleStyle(.hit)
            .hitRowPadding()
            .disabled(working == .rule)
            .accessibilityIdentifier("stream-ring-only-task")
            if inbox.onlyStartingWithTask {
                // George, 2026-11-23: "Jarvis and Tars as selectable wake words instead of only Task". The last one on
                // stays on.
                ForEach(WakeWord.allCases, id: \.self) { word in
                    let chosen = inbox.chosenWakeWords.contains(word)
                    Toggle(isOn: Binding(get: { chosen }, set: { on in
                        run(.rule) { await inbox.setWakeWord(word, on: on) }
                    })) {
                        HITMenuRowLabel(word.spoken, subtitle: StreamRingWords.wakeWordExample(word), systemImage: "quote.bubble")
                    }
                    .toggleStyle(.hit)
                    .hitRowPadding()
                    .disabled(working == .rule || (chosen && inbox.chosenWakeWords.count == 1))
                    .accessibilityIdentifier("stream-ring-wake-\(word.rawValue)")
                }
            }
            if let ruleProblem {
                problemRow(ruleProblem)
                    .accessibilityIdentifier("stream-ring-only-task-problem")
            }
        }
        HITGroup {
            HITMenuRow(StreamRingWords.disconnect, subtitle: StreamRingWords.disconnectSubtitle, systemImage: "xmark.circle",
                       role: .destructive, accessory: .none) { askingDisconnect = true }
                .accessibilityIdentifier("stream-ring-disconnect")
        }
    }

    private func statusRow(_ inbox: StreamInbox, now: Date) -> some View {
        let trouble = inbox.problem != nil || inbox.relayTrouble != nil
        let words = StreamRingWords.status(problem: inbox.problem, relayTrouble: inbox.relayTrouble,
                                           source: inbox.relayStatus?.source(now: now), lastCapture: inbox.lastCaptureAt,
                                           addedToday: inbox.addedToday, wake: inbox.wakeWords, now: now)
        return HStack(alignment: .center, spacing: HITSpacing.m) {
            Image(systemName: trouble ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(trouble ? HITColor.dueTomorrow : HITColor.dueToday)
                .frame(width: HITRowMetrics.iconColumn, height: HITRowMetrics.iconHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(StreamRingWords.connected)
                    .font(HITType.body)
                    .foregroundStyle(HITColor.text)
                Text(StreamRingWords.keepingPartsWhole(words))
                    .font(HITType.caption)
                    .foregroundStyle(trouble ? HITColor.dueTomorrow : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: HITSpacing.s)
            if inbox.isChecking {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hitRowPadding()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stream-ring-status")
    }

    private func run(_ work: Work, _ body: @escaping () async -> StreamInboxProblem?) {
        guard working == nil else { return }
        working = work
        if work == .rule { ruleProblem = nil } else { actionProblem = nil }
        Task {
            let problem = await body()
            working = nil
            // The status line says a check's trouble; a row's own trouble shows under its group.
            switch work {
            case .checking: break
            case .rule: ruleProblem = problem?.words
            default: actionProblem = problem?.words
            }
        }
    }

    private func problemRow(_ words: String) -> some View {
        HITMenuRowLabel(words, systemImage: "exclamationmark.triangle.fill", iconTint: HITColor.dueTomorrow)
            .foregroundStyle(HITColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hitRowPadding()
    }

    // MARK: Behind the gesture

    private var troubleshootingGroup: some View {
        let status = inbox?.relayStatus
        return HITGroup(Troubleshooting.title, footer: Troubleshooting.footer) {
            VStack(alignment: .leading, spacing: HITSpacing.s) {
                ForEach(StreamRingWords.troubleshootingRows(deviceID: inbox?.deviceID, origin: inbox?.origin, status: status),
                        id: \.title) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                        Text(row.value).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
                    }
                    .font(HITType.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .hitRowPadding()
            .padding(.vertical, HITSpacing.xs)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stream-ring-troubleshooting")
    }
}

/// The page's words. None a person reaches without the gesture names how HITList syncs (`StreamRingSettingsTests`).
enum StreamRingWords {
    static let title = "Stream Ring"
    static let subtitle = "Tasks you say to the ring"
    static let intro = "Say a task to your Stream ring and it lands here, phone in your pocket. It needs a small relay of your own, set up once from a Mac."
    static let linkPlaceholder = "Inbox link"
    static let connect = "Connect"
    static let connecting = "Connecting…"
    static let connected = "Connected"
    static let checkNow = "Check now"
    static let checking = "Checking…"
    static let sendTest = "Send a test capture"
    static let sendTestSubtitle = "Adds “\(InboxAPI.testText)” to your Inbox"
    static let sending = "Sending…"
    static let onlyTaskFooter = "Off: everything you say to the ring becomes a task. On: only what starts with a word you choose does, “Hey Jarvis” too, and the rest stays in Stream."

    /// The rule's switch, named with the words chosen: "Only captures that start with “Task” or “Jarvis”".
    static func onlyStarting(_ words: [WakeWord]) -> String { "Only captures that start with \(WakeWord.quoted(words))" }

    /// Under each wake word: what to say.
    static func wakeWordExample(_ word: WakeWord) -> String { "“\(word.spoken), buy milk tomorrow”" }
    static let chatTip = "In Stream, tap the chat bubble in the Stream tab to turn Chat off, so Stream doesn't answer each capture or take a task for a question."
    static let disconnect = "Disconnect"
    static let disconnectSubtitle = "Removes the inbox key from this device only"
    static let disconnectQuestion = "Disconnect this device?"
    static let disconnectMessage = "Captures wait in your relay for your other devices. Connect again any time with the inbox link."

    /// The status line under "Connected": "from Stream every minute · last capture 5 min ago · 3 added today · wakes this
    /// iPhone when you speak", or the trouble: this device's own first, then the relay's (review, finding 3).
    static func status(problem: StreamInboxProblem?, relayTrouble: String? = nil, source: InboxStatus.Source?,
                       lastCapture: Date?, addedToday: Int, wake: String? = nil, now: Date) -> String {
        if let problem { return problem.words }
        if let relayTrouble { return relayTrouble }
        var parts: [String] = []
        if let source, let words = sourceWords(source) { parts.append(words) }
        parts.append(lastCapture.map { "last capture \(ago($0, now: now))" } ?? "no captures yet")
        if addedToday > 0 { parts.append("\(addedToday) added today") }
        if let wake { parts.append(wake) }
        return parts.joined(separator: " · ")
    }

    /// The relay's sign-in to Stream came with no way to renew it (no refresh token).
    static let notRenewable = "Stream gave your relay no way to renew its sign-in: reconnect Stream when it ends."
    /// The webhook's last body had no words or no id the relay could read.
    static let webhookUnreadable = "The last capture Stream pushed couldn't be read. Captures said since may be missing."

    static func wakeOn(_ device: String) -> String { "wakes this \(device) when you speak" }
    static func wakeNoToken(_ device: String) -> String { "can't wake this \(device) yet: it has no push token" }
    static func wakeTrouble(_ device: String, _ trouble: String) -> String { "can't wake this \(device): \(trouble)" }
    static let wakeUnconfirmed = "wake-ups not confirmed yet"
    /// How long a push Apple took still counts as proof.
    static let wakeConfirmedFor: TimeInterval = 30 * 86_400

    /// The status line's word on wake-ups (round 3, finding 3): "wakes this iPhone when you speak" only once Apple has
    /// taken a push for this device in the last 30 days with nothing failing since; "wake-ups not confirmed yet" before
    /// that; this device's own trouble in words (a refused token, a key that can't be used, Apple unreachable). Nil
    /// while the relay has no Apple push key (they are off, not wrong).
    static func wake(device: String, configured: Bool, hasToken: Bool, state: InboxPushState?, now: Date) -> String? {
        guard configured else { return nil }
        guard hasToken else { return wakeNoToken(device) }
        if let trouble = state?.lastError { return wakeTrouble(device, trouble) }
        guard let state, state.registered, let woken = state.lastOkAt,
              now.timeIntervalSince(woken) < wakeConfirmedFor else { return wakeUnconfirmed }
        return wakeOn(device)
    }

    /// The line as drawn: a short part ("3 added today", "last capture 5 min ago") never breaks inside itself, and each
    /// "·" stays at the end of the line before, so a wrap falls between parts ("· 3" at a line's end read as a stray
    /// number on the Mac; a line opening with "·" on the iPhone).
    static func keepingPartsWhole(_ line: String) -> String {
        line.components(separatedBy: " · ")
            .map { $0.count <= 24 ? $0.replacingOccurrences(of: " ", with: "\u{00A0}") : $0 }
            .joined(separator: "\u{00A0}· ")
    }

    static func sourceWords(_ source: InboxStatus.Source) -> String? {
        switch source {
        case .everyMinute: "from Stream every minute"
        case .pushed: "pushed by Stream"
        case .both: "pushed by Stream, and checked every minute"
        case .none: nil
        }
    }

    /// "just now", "5 min ago", "3 hr ago", "yesterday", "4 days ago".
    static func ago(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400, calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) hr ago" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 1 ? "yesterday" : "\(days) days ago"
    }

    static func streamActionTitle(_ action: InboxStatus.StreamAction) -> String {
        action == .connect ? "Connect Stream…" : "Reconnect Stream…"
    }

    static func streamActionSubtitle(_ action: InboxStatus.StreamAction, stream: InboxStatus.StreamConnection?, now: Date) -> String {
        if action == .connect { return "Signs your relay in to Stream, free, in your browser" }
        guard let stream, stream.connected, let days = stream.daysLeft(now: now) else {
            return "Stream's connection to your relay has ended"
        }
        switch days {
        case 0: return "Stream's connection to your relay ends today"
        case 1: return "Stream's connection to your relay ends tomorrow"
        default: return "Stream's connection to your relay ends in \(days) days"
        }
    }

    struct Row: Equatable {
        let title: String
        let value: String
    }

    /// Behind the gesture: this device, the relay, and what the relay last heard from Stream (how we learn what Stream
    /// really sends).
    static func troubleshootingRows(deviceID: String?, origin: String?, status: InboxStatus?) -> [Row] {
        func time(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .standard) ?? "never" }
        func list(_ names: [String]?) -> String { (names ?? []).isEmpty ? "none yet" : (names ?? []).joined(separator: ", ") }
        var rows = [Row(title: "This device", value: deviceID ?? "not started")]
        guard let origin else { return rows }
        rows.append(Row(title: "Relay", value: origin))
        guard let status else { return rows }
        rows.append(Row(title: "Waiting in the relay", value: "\(status.pending)"))
        rows.append(Row(title: "Last capture's fields (\(status.lastSource ?? "no source yet"))", value: list(status.lastFields)))
        if let webhook = status.webhook {
            rows.append(Row(title: "Webhook's last body", value: webhook.lastReceivedAt == nil ? "never"
                            : "\(time(webhook.lastReceivedAt)), \(webhook.lastResult ?? "?"): \(list(webhook.lastFields))"))
        }
        if let stream = status.stream {
            var value = stream.connected ? "connected" : (stream.approvedAt == nil ? "never connected" : "ended")
            if let approved = stream.approvedAt { value += ", approved \(time(approved)), ends \(time(stream.expiresAt))" }
            rows.append(Row(title: "Stream's connection", value: value))
            rows.append(Row(title: "Last poll", value: time(stream.lastPollAt) + (stream.lastError.map { ": \($0)" } ?? "")))
            rows.append(Row(title: "Stream tool's arguments", value: list(stream.toolArguments)))
            rows.append(Row(title: "Interaction fields", value: list(stream.interactionFields)))
            if let shape = stream.answerShape {
                rows.append(Row(title: "Stream's unread answer", value: "content \(list(shape.contentTypes)), JSON \(shape.json.map { $0 ? "yes" : "no" }.joined(separator: ", ")), keys \(list(shape.keys))"))
            }
        }
        if let push = status.push {
            rows.append(Row(title: "Wake-ups", value: push.configured
                ? "on, \(push.devices) device\(push.devices == 1 ? "" : "s"), last sent \(time(push.lastSentAt))\(push.lastError.map { ": \($0)" } ?? "")"
                : "off (no Apple push key on the relay)"))
            for wake in push.byDevice ?? [] {
                let state = wake.refused ? "refused" : wake.lastOkAt.map { "Apple took one \(time($0))" } ?? "not confirmed yet"
                rows.append(Row(title: "Wake-ups for \(wake.device)", value: state + (wake.lastError.map { ": \($0)" } ?? "")))
            }
        }
        if let rule = status.settings {
            let words = rule.wakeWords.map(\.spoken).joined(separator: ", ")
            rows.append(Row(title: "The relay's rule", value: rule.onlyStartingWithTask ? "only captures that start with \(words)" : "every capture (wake words dropped: \(words))"))
        }
        return rows
    }
}

/// Where Settings lists Stream Ring (round 36): on a device connected to a relay, or where the troubleshooting rows are
/// shown (George's devices after seven taps on Settings → About → Version, and a Debug side store), and nowhere else.
/// A friend has no ring and no relay of their own, and the row pushed About further below an iPhone 17's fold.
enum StreamRingListing {
    nonisolated static func isListed(connected: Bool, troubleshootingShown: Bool, demo: Bool = false) -> Bool {
        connected || troubleshootingShown || demo
    }

    @MainActor
    static func isListed(revealed: Bool) -> Bool {
        isListed(connected: StreamInbox.shared?.isConnected == true,
                 troubleshootingShown: Troubleshooting.isShown(revealed: revealed), demo: isDemo)
    }

    /// `-streamInboxDemo YES` on a Debug side store: the UI tests open the page as a friend would after connecting.
    private static var isDemo: Bool {
        #if DEBUG
        StreamInboxDebug.isSideStore && UserDefaults.standard.bool(forKey: StreamInboxDebug.demoKey)
        #else
        false
        #endif
    }
}
