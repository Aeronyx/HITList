import SwiftUI
import Observation
import HITListCore

/// Which label hides a task from Claude just now, for whatever shows a label (round 45, brief 244; George: "Give the @private label a
/// different highlight or some other distinguisher so the user knows it's understood when typed"), and how quietly that is said (round 46:
/// "the blue is pretty but too bright for a tag that's supposed to mark something as private").
///
/// Only while it does what it says. With Claude integration off on this device no label does, nor one the rule goes by without hiding by it
/// (`ClaudeAccessRule.hides(label:)`; its name is the person's own choice, in Settings). Asked by every row and at every letter typed, so the
/// rule is kept here, and the settings are read again only when they change (`ClaudeSettings` says so).
@MainActor
@Observable
final class HiddenFromClaude {
    /// The app's own; a test brings another.
    static var shared = HiddenFromClaude()

    /// How it is told apart, everywhere: a small lock in the gray of a row's small things. A task's row has it at the end of its title's line
    /// and leaves the label out (`TaskRowLock`).
    nonisolated static let symbol = "lock.fill"
    nonisolated static var gray: Color { Theme.secondaryText }
    /// The box behind the finished label in a title that is being typed, and the lock in it: no color, where every other phrase has one, so
    /// the step from "@privat" to "@private" is seen. (Of four grays tried on the card the calmest that still is: as light as the other
    /// boxes, and lighter than "p4"'s.)
    nonisolated static let highlight = Color(hex: "#B3B6BC")
    /// Said where somebody asks (a mouse at rest, VoiceOver) and, small, in the labels card.
    nonisolated static let words = "Hidden from Claude"
    /// The same in the middle of a sentence that VoiceOver says.
    nonisolated static let spoken = "hidden from Claude"

    /// Nil while Claude integration is off.
    private(set) var rule: ClaudeAccessRule?
    @ObservationIgnored private let settings: ClaudeSettings
    /// What was asked under this rule: comparing two names letter by letter is more than a row should do each time it is drawn.
    @ObservationIgnored private var answers: [String: Bool] = [:]

    init(settings: ClaudeSettings = ClaudeSettings()) {
        self.settings = settings
        refresh()
    }

    /// The settings were written, wherever that was.
    nonisolated static func settingsChanged() { Task { @MainActor in shared.refresh() } }

    func refresh() {
        let now = settings.isAllowed ? settings.rule : nil
        guard now != rule else { return }
        answers = [:]
        rule = now
    }

    /// Whether a label of this name ("private", without its "@") hides the task that has it.
    func hides(_ label: String) -> Bool {
        guard let rule else { return false }
        if let answer = answers[label] { return answer }
        if answers.count > 500 { answers = [:] } // every beginning of a word that is typed is a name
        let answer = rule.hides(label: label)
        answers[label] = answer
        return answer
    }
}

extension TaskItem {
    /// One of its labels hides it from Claude.
    @MainActor var isHiddenFromClaude: Bool { (labels ?? []).contains { HiddenFromClaude.shared.hides($0.name) } }

    /// The labels its row writes out: the one that hides it is the lock at the title's end (`TaskRowLock`).
    @MainActor var labelsInARow: [TaskLabel] { labelList.filter { !HiddenFromClaude.shared.hides($0.name) } }
}

extension QuickAddToken {
    /// A label typed that hides the task from Claude ("@private", "@\"Not for Claude\""), by the name the parser reads in it.
    @MainActor var hidesFromClaude: Bool { labelName.map(HiddenFromClaude.shared.hides) ?? false }
}
