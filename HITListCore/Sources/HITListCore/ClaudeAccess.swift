import Foundation

/// Which tasks Claude may see (brief 43). Labels carry the rule, so it needs no schema change:
/// either only the tasks labelled `sharedLabel` ("Only tasks with @claude", the default since brief 55),
/// or every task except those labelled `hiddenLabel` ("All tasks but @private").
///
/// `hiddenLabel` hides in both modes (brief 216, second round; until then @claude decided alone in its own): a task that
/// is @private, or that sits anywhere under one that is, is never Claude's, whatever other label it has. A subtask
/// otherwise follows the task it belongs to. A hidden task is invisible to every connector tool and to the export: not
/// listed, not counted, not reachable by id, not searchable.
/// A Group or label is shown only when it has no tasks at all or at least one visible task, so the name
/// of a Group that holds nothing but hidden tasks never reaches Claude either.
public struct ClaudeAccessRule: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        /// Claude sees every task except those labelled `hiddenLabel`.
        case allExceptHidden = "allExcept"
        /// Claude sees only the tasks labelled `sharedLabel`, and of those none labelled `hiddenLabel`.
        case onlyShared = "onlyShared"
    }

    public static let defaultHiddenLabel = "private"
    public static let defaultSharedLabel = "claude"

    public var mode: Mode
    public var hiddenLabel: String
    public var sharedLabel: String

    /// The default shares nothing until a task is labelled @claude (George, 2026-11-05).
    public init(mode: Mode = .onlyShared, hiddenLabel: String = defaultHiddenLabel,
                sharedLabel: String = defaultSharedLabel) {
        self.mode = mode
        self.hiddenLabel = Self.normalized(hiddenLabel, fallback: Self.defaultHiddenLabel)
        self.sharedLabel = Self.normalized(sharedLabel, fallback: Self.defaultSharedLabel)
    }

    /// A label name as typed in Settings ("@Private ") → the stored form ("Private"): trimmed, no
    /// leading "@", inner whitespace removed (quick add's labels are one word). Empty falls back.
    public static func normalized(_ name: String, fallback: String) -> String {
        var trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("@") { trimmed.removeFirst() }
        trimmed = trimmed.filter { !$0.isWhitespace }
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// The label this mode turns on: "private" (hides) or "claude" (shows).
    public var ruleLabel: String { mode == .allExceptHidden ? hiddenLabel : sharedLabel }

    /// Whether two names are one label, however each was typed: "Not for Claude" on the label card or from Todoist is the
    /// "NotforClaude" that Settings keeps. Capitals, accents, spaces, an "@" in front and characters that draw nothing are
    /// left out on both sides. (Until brief 216's third round only capitals were, and a hiding label of several words hid
    /// nothing.)
    public static func isSameLabel(_ a: String, _ b: String) -> Bool { a == b || key(a) == key(b) }

    private static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var key = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars where !scalar.properties.isWhitespace {
            switch scalar.properties.generalCategory {
            case .format, .control: continue
            default: if scalar != "@" || !key.isEmpty { key.append(scalar) }
            }
        }
        return String(key)
    }

    /// Whether a label of this name is one the rule goes by. Which tasks Claude sees hangs on their names, so no tool of
    /// Claude's renames them, makes another label one of them, or deletes them (brief 222).
    public func goesBy(label name: String) -> Bool {
        [hiddenLabel, sharedLabel].contains { Self.isSameLabel(name, $0) }
    }

    /// Whether a label of this name hides the tasks that have it, and what is under them.
    public func hides(label name: String) -> Bool { hides([name]) }

    /// Whether these labels hide a task, in either mode. With one name given to both, in "Only tasks with @claude" it
    /// shares, as the page says it does; it would otherwise show nothing at all.
    private func hides(_ labelNames: [String]) -> Bool {
        guard !labelNames.isEmpty else { return false }
        if mode == .onlyShared, Self.isSameLabel(hiddenLabel, sharedLabel) { return false }
        return labelNames.contains { Self.isSameLabel($0, hiddenLabel) }
    }

    /// Whether a task in its own right with these labels is visible.
    public func allows(labelNames: [String]) -> Bool {
        guard !hides(labelNames) else { return false }
        return mode == .allExceptHidden || labelNames.contains { Self.isSameLabel($0, sharedLabel) }
    }

    /// No task sits this deep. Sub-tasks go one level, but two devices can nest them further until the next tidying
    /// (`Deduplicator.repairSubtasks`), or in a ring.
    private static let deepest = 50

    /// Whether `task` is visible: neither it nor any task above it is @private (round 32, brief 157: nested under a
    /// visible task, a private one used to show; brief 216: two below a private one, too), and the task at the top is
    /// one this mode shows.
    public func isVisible<T>(_ task: T, labelNames: (T) -> [String], parent: (T) -> T?) -> Bool {
        var current = task
        for _ in 0..<Self.deepest {
            let names = labelNames(current)
            guard !hides(names) else { return false }
            guard let above = parent(current) else { return allows(labelNames: names) }
            current = above
        }
        return false
    }

    /// The visible tasks among `tasks`, in their order.
    public func visible<T>(_ tasks: [T], labelNames: (T) -> [String], parent: (T) -> T?) -> [T] {
        tasks.filter { isVisible($0, labelNames: labelNames, parent: parent) }
    }

    /// Whether a Group or label holding these tasks may be named: it holds none, or a visible one.
    public func showsContainer<T>(holding tasks: [T], labelNames: (T) -> [String], parent: (T) -> T?) -> Bool {
        tasks.isEmpty || tasks.contains { isVisible($0, labelNames: labelNames, parent: parent) }
    }

    /// The labels a task Claude adds or edits must keep: in `onlyShared` mode the shared label, so a
    /// task Claude made or changed never drops out of its own sight by accident. Returns `labelNames`
    /// with it added when missing. A task given @private is left as it is: it was hidden on purpose.
    public func labelsKeepingAccess(_ labelNames: [String]) -> [String] {
        guard mode == .onlyShared, !hides(labelNames), !labelNames.contains(where: { Self.isSameLabel($0, sharedLabel) }) else { return labelNames }
        return labelNames + [sharedLabel]
    }
}
