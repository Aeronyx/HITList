import SwiftUI

/// The clipboard as quick add's "Paste" uses it. Whether it holds text is asked freely, which asks the person nothing; its words are
/// read only when they press Paste. iOS asks then, the first time, and from then on shows "Paste from Other Apps" on HITList's page.
///
/// On iOS never on the main thread: another device's clipboard may be on its way, and iOS answers only once its question has been.
enum QuickAddClipboard {
    #if os(iOS)
    typealias Name = UIPasteboard.Name
    private static var board: UIPasteboard? { name == .general ? .general : UIPasteboard(name: name, create: true) }

    static func hasText() async -> Bool {
        #if DEBUG
        if pretended != nil { return true }
        #endif
        return await Task.detached(priority: .userInitiated) { board?.hasStrings ?? false }.value
    }

    /// Nil when it may not be read.
    static func text() async -> String? {
        #if DEBUG
        if let pretended { return pretended }
        #endif
        return await Task.detached(priority: .userInitiated) { board?.string }.value
    }

    #if DEBUG
    /// `HITLIST_CLIPBOARD` in the environment: for UI tests. A simulator answers the system's question with no before anybody sees it.
    private static var pretended: String? { ProcessInfo.processInfo.environment["HITLIST_CLIPBOARD"] }
    #endif
    #else
    typealias Name = NSPasteboard.Name

    @MainActor static func hasText() async -> Bool { NSPasteboard(name: name).availableType(from: [.string]) != nil }

    @MainActor static func text() async -> String? { NSPasteboard(name: name).string(forType: .string) }
    #endif

    /// Tests name one of their own.
    nonisolated(unsafe) static var name = Name.general

    /// Where the person can allow it.
    static var settings: URL? {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")
        #endif
    }
}

extension QuickAddNotice {
    static let pasteRefused = QuickAddNotice(words: "HITList can’t paste from other apps.", settings: QuickAddClipboard.settings)
}

extension View {
    /// Keeps `hasText` true while the clipboard holds text: looked at as the card comes and whenever the person comes back from another
    /// app, where they may have copied something.
    func watchesClipboard(_ hasText: Binding<Bool>) -> some View {
        modifier(ClipboardWatch(hasText: hasText))
    }
}

private struct ClipboardWatch: ViewModifier {
    @Binding var hasText: Bool

    private static var comesBack: Notification.Name {
        #if os(iOS)
        UIApplication.didBecomeActiveNotification
        #else
        NSApplication.didBecomeActiveNotification
        #endif
    }

    func body(content: Content) -> some View {
        content
            .task { await look() }
            .onReceive(NotificationCenter.default.publisher(for: Self.comesBack)) { _ in Task { await look() } }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in Task { await look() } }
            #endif
    }

    private func look() async {
        let now = await QuickAddClipboard.hasText()
        if now != hasText { hasText = now }
    }
}

/// "Add 7 tasks" or "Keep as one", in the card where its chips were, under the first tasks as they would be.
struct PastedTasksQuestion: View {
    let question: PastedQuestion
    var onAdd: () -> Void
    var onKeep: () -> Void
    var onForget: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.m) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(question.first.indices, id: \.self) { index in
                    let task = question.first[index]
                    HStack(spacing: HITSpacing.s) {
                        // As a sub-task's line begins (`subtaskLines`).
                        Image(systemName: "circle")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Theme.secondaryText.opacity(0.7))
                            .frame(width: 18)
                        Text(task.title).lineLimit(1).foregroundStyle(HITColor.text)
                        if let due = task.due {
                            Text(DueFormatter.text(for: due, hasTime: task.hasTime))
                                .lineLimit(1)
                                .foregroundStyle(HITColor.due(due, hasTime: task.hasTime))
                                .layoutPriority(1)
                        }
                        if task.labels.contains(where: HiddenFromClaude.shared.hides) { HiddenFromClaudeMark() }
                    }
                }
                if let rest = question.rest {
                    Text(rest).foregroundStyle(Theme.secondaryText).padding(.leading, 18 + HITSpacing.s)
                }
            }
            .font(HITType.subheadline)
            .accessibilityElement(children: .combine)
            // Beside each other wherever the words fit; one under the other at the largest sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HITSpacing.s) {
                    forget
                    Spacer(minLength: 0)
                    keep
                    add
                }
                VStack(alignment: .trailing, spacing: HITSpacing.s) {
                    add
                    HStack(spacing: HITSpacing.s) {
                        forget
                        Spacer(minLength: 0)
                        keep
                    }
                }
            }
        }
        // As the chips whose place it takes: its buttons are capsules of one height.
        .dynamicTypeSize(...HITType.controlSizeCap)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickAddPastedQuestion")
    }

    private var add: some View {
        Button(question.add, action: onAdd)
            .buttonStyle(HITButtonStyle(.primary, size: Self.size))
            .accessibilityIdentifier("quickAddSeveral")
    }

    private var keep: some View {
        Button("Keep as one", action: onKeep)
            .buttonStyle(HITButtonStyle(.secondary, size: Self.size))
            .accessibilityIdentifier("quickAddKeepAsOne")
    }

    private var forget: some View {
        Button(action: onForget) { Image(systemName: "xmark") }
            .buttonStyle(HITButtonStyle(.ghost, size: Self.size, shape: .circle))
            // Its middle under the middle of the lines' circles.
            .padding(.leading, 9 - Self.size.height / 2)
            #if os(iOS)
            // The Mac's Escape reaches the card itself (`onExitCommand`): both would close it as well.
            .keyboardShortcut(.cancelAction)
            #endif
            .accessibilityLabel("Don’t paste")
            .help("Don’t paste (Esc)")
    }

    #if os(iOS)
    private static let size = HITButtonStyle.Size.regular
    #else
    private static let size = HITButtonStyle.Size.small
    #endif
}
