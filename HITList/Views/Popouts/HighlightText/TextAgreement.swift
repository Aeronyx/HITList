import Foundation

/// Who is right when the title's text view and its owner hold different texts (brief 220).
///
/// The text view is where keys land; the owner (the card's draft) is told of each change and draws the field again. An
/// update that differs from what the view shows used to be taken for the owner changing the text (a chip, a pick from the
/// reminder list) and was written into the view. It can also be **older**: drawn from before the last keys, or drawn while
/// the view held keys it had not told yet, as an iPhone's keyboard leaves it for a moment. Written into the view it took
/// those keys away (George's iPhone, 2026-12-03: " !30mb" typed in half a second left "0mb").
///
/// So the field remembers the text both last agreed on and what it has told since. A text that is one of those is no
/// change of the owner's: the view keeps what it shows, and a turn later, when every state written meanwhile has landed,
/// the owner's text as it is then decides (`settle`). Any other text is the owner's and is taken at once.
struct TextAgreement: Equatable {
    /// The text both held when they were last in step.
    private(set) var agreed: String
    /// What the view told its owner since, oldest first.
    private(set) var told: [String] = []

    /// Plenty for the keys of one frame, and a bound for an owner that never answers.
    static let limit = 64

    init(_ text: String = "") { agreed = text }

    enum Reading: Equatable {
        /// The same text on both sides.
        case inStep
        /// Not a change of the owner's as far as this update can say: keep the view's text and `settle` a turn later.
        case older
        /// The owner changed the text: take it.
        case owners
    }

    enum Settling: Equatable {
        case nothing
        /// The owner holds the last text it was told; the view is ahead and has not said so.
        case tellOwner
        /// The owner decided otherwise after it was told (it cleared the card, put a text back).
        case takeOwners
    }

    /// Both hold `text`.
    mutating func agree(_ text: String) {
        agreed = text
        told.removeAll()
    }

    /// The view told its owner `text`.
    mutating func tell(_ text: String) {
        told.append(text)
        if told.count > Self.limit { told.removeFirst(told.count - Self.limit) }
    }

    /// An update carries `owner` while the view shows `shown`.
    mutating func read(_ owner: String, shown: String) -> Reading {
        if owner == shown {
            agree(shown)
            return .inStep
        }
        return owner == agreed || told.contains(owner) ? .older : .owners
    }

    /// A turn after the two were seen to differ: `owner` is the owner's text as it is now, outside any update. What was
    /// told is not forgotten here, even in step: updates drawn from before the last keys may still be on their way, and
    /// only one that shows the view's own text (`read`) says they have all been.
    func settle(owner: String, shown: String) -> Settling {
        if owner == shown { return .nothing }
        return owner == (told.last ?? agreed) ? .tellOwner : .takeOwners
    }
}

/// Whether the text the owner is being told is Undo's or Redo's and not typing: words it brings back are the words that were
/// there. Set by the text views around the one write to the owner, on the main thread, and read by the owner's text as it
/// changes (`TaskEditorDraft.title`): a binding has no room for a word beside the value.
enum TitleUndo {
    enum Way { case undo, redo }

    nonisolated(unsafe) private(set) static var way: Way?

    static func isUnderWay(_ history: UndoManager?) -> Bool { history?.isUndoing == true || history?.isRedoing == true }

    static func telling(_ history: UndoManager?, _ write: () -> Void) {
        way = history?.isUndoing == true ? .undo : history?.isRedoing == true ? .redo : nil
        defer { way = nil }
        write()
    }
}
