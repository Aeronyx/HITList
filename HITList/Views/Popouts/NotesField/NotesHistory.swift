import Foundation
import HITListCore

/// Undo and Redo of a description: each step keeps the whole of what was there before it, the words, their look and the selection
/// (round 44, brief 232).
///
/// The system's own could not be built on. On iOS 27.2 a text view that is changed in any way but by the keyboard (a list's marker,
/// a bold word, a line's indents) forgets every letter typed before that: of the 16 steps of a test 5 were left. Changed through
/// `replace(_:withAttributedText:)` it kept them, but took some words back letter by letter and others whole, and letters typed over bold
/// ones lost what this app keeps with them. On the Mac AppKit takes everything back rightly, and then selects all it put back: after
/// Return in a numbered list, the whole rest of the list.
@MainActor
final class NotesHistory {
    struct State: Equatable {
        var notes = NotesText()
        var selection = NSRange(location: 0, length: 0)
    }

    /// What a change was, for which of them are one step.
    enum Kind: Equatable {
        /// Letters that end at `at`, or a deletion that does: the next ones go on with the step if they begin there.
        case typing(from: Int, at: Int)
        case deleting(from: Int, at: Int)
        /// A step of its own: a line, a list, a style, a paste, what the keyboard corrects.
        case step
    }

    /// The text view's, so ⌘Z, a shake, three fingers and the Edit menu all come here.
    let undoManager = UndoManager()
    /// Puts a state on the screen.
    private let show: (State) -> Void
    private let now: () -> State
    private var last: Kind = .step

    /// Whole states: a bound for a long description that is written in for hours.
    static let steps = 200

    init(now: @escaping () -> State, show: @escaping (State) -> Void) {
        self.now = now
        self.show = show
        // A step is what a key did, not what the run loop happened to see together: the space that makes a list is one, the list the next.
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = Self.steps
    }

    /// The text changed from `before` to what it is now.
    func changed(from before: State, _ kind: Kind) {
        let goesOn = switch (last, kind) {
        case (.typing(_, let end), .typing(let from, _)), (.deleting(_, let end), .deleting(let from, _)): end == from
        default: false
        }
        last = kind
        if !goesOn || !undoManager.canUndo { register(before) }
    }

    /// The next letter begins a step: the caret went elsewhere, the keyboard left.
    func breakStep() { last = .step }

    func forget() {
        undoManager.removeAllActions()
        last = .step
    }

    private func register(_ state: State) {
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { history in
            MainActor.assumeIsolated {
                history.register(history.now())
                history.last = .step
                history.show(state)
            }
        }
        undoManager.endUndoGrouping()
    }
}
