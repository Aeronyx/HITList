import SwiftUI
import HITListCore

/// The quick-add title: `HITField`'s box (`HITFieldChrome`) around a wrapping text field, with each
/// recognised token (dates, times, repeats, `#project`, `@label`, `p1`-`p4`, `!15mb`) tinted behind the
/// text as you type, in a lightly rounded box that reads as a button. Highlights of the same colour with
/// only spaces between them are one box ("[tom 4]", brief 37). A box is switched off two ways (George,
/// 2026-11-05): a tap or click on it, or Backspace with the caret right after it, which deletes nothing the
/// first time (the next Backspace deletes a letter). Either way `onDisable` runs once per token in the box
/// and the words stay as plain title text; Undo brings the box back (`onEnable`). Return never starts a new
/// line: on the Mac it submits, on iOS it does nothing (`TitleReturn`, brief 36). `bordered: false` drops
/// the box, for the quick-add card where the card itself is the frame.
///
/// How the highlights are drawn and hit (brief 47): the field is the platform's own text view
/// (`HighlightTextField`: `UITextView` / `NSTextView` on TextKit 1), whose layout manager draws each box
/// behind its glyphs from the text view's own line layout, so boxes sit on the words at every width, wrap
/// and scroll. The same view hit-tests the boxes for taps, clicks, the Mac's pointing hand and the iPad
/// pointer, and owns Backspace; nothing is layered above it.
struct TokenHighlightField: View {
    let placeholder: String
    @Binding var text: String
    var tokens: [QuickAddToken]
    var priority: Priority
    /// Whether the title has the keyboard: the owner sets it to ask, the field sets it when a tap (or another
    /// field) moves the keyboard. A plain binding, not `@FocusState`: SwiftUI's focus system drove the text
    /// view too, and on the iPhone it dropped a "let go" that came after the title took the keyboard but
    /// before SwiftUI's state said so (about 1 run in 4 of the focus test; a chip's popover opening right after
    /// another closed would have kept the keyboard up). The text views are now the only thing that moves it.
    var focus: Binding<Bool>
    var bordered = true
    /// A highlight was tapped, clicked or backspaced; nil leaves the highlights as decoration.
    var onDisable: ((QuickAddToken) -> Void)? = nil
    /// Undo of `onDisable`: the token lights up again. Nil: switching off is not undoable.
    var onEnable: ((QuickAddToken) -> Void)? = nil
    /// The text's look; nil is the quick-add title's (`HighlightTextStyle.current()`). The task editor passes
    /// its larger title (`HighlightTextStyle.editorTitle`, brief 65).
    var look: HighlightTextStyle? = nil
    /// Where the caret is as the text view moves it, a UTF-16 offset into `text`; nil with a selection, while an input
    /// method composes, or without the keyboard. The reminder list on "!" answers the word at the caret (brief 175).
    var onCaretChange: ((Int?) -> Void)? = nil
    /// Where the caret goes with the owner's next text (a row picked from the reminder list): applied once.
    var caretRequest: HighlightCaretRequest? = nil
    /// Several lines pasted (dropped, dictated) over `range` of the text (UTF-16). True: the owner asks about them and the text stays as
    /// it is. Nil or false: they become one line, as ever.
    var onLines: ((_ lines: String, _ range: NSRange) -> Bool)? = nil
    /// Words the owner puts in where the caret is, as a paste would: applied once.
    var insertion: HighlightInsertion? = nil
    var onSubmit: () -> Void

    /// The highlight's corners (George, brief 28: "slightly rounded, like a button").
    static let highlightRadius: CGFloat = 4
    /// The highlight's tint strength, as before.
    static let highlightOpacity: Double = 0.3

    var body: some View {
        if bordered {
            field.modifier(HITFieldChrome(isFocused: focus.wrappedValue))
        } else {
            field
        }
    }

    private var field: some View {
        HighlightTextField(placeholder: placeholder, text: $text, runs: runs, style: look ?? .current(),
                           isFocused: focus.wrappedValue, onFocusChange: { report($0) },
                           onCaretChange: onCaretChange, caretRequest: caretRequest, onLines: onLines, insertion: insertion,
                           onSubmit: onSubmit)
            .textPointer()
            .frame(maxWidth: .infinity, alignment: .leading)
            // For who does not see the lock.
            .onChange(of: tokens.contains { !$0.isSuperseded && $0.hidesFromClaude }) { _, hides in
                if hides { AccessibilityNotification.Announcement(HiddenFromClaude.words).post() }
            }
            .onChange(of: text) { old, new in
                // The text views turn Return and pasted line breaks into what they should be before they land;
                // a line break that arrives some other way (the owner's text) is resolved here, as before.
                guard let outcome = TitleReturn.resolve(old: old, new: new) else { return }
                text = outcome.text
                if outcome.submits { onSubmit() }
            }
    }

    /// The field telling the owner where the keyboard went (a tap, another field): marked, so the update it
    /// causes is not taken for the owner asking (`HighlightFocusReport`).
    private func report(_ focused: Bool) {
        var transaction = Transaction()
        transaction[HighlightFocusReport.self] = true
        withTransaction(transaction) { focus.wrappedValue = focused }
    }

    /// The boxes as the text view keeps them: place, colour, words, and switching off and back on.
    private var runs: [HighlightRun] {
        let tokens = Self.drawable(tokens, in: text)
        return Self.spans(tokens, in: text, priority: priority).map { span in
            let members = span.tokens.map { tokens[$0] }
            let tint = PopoutTint.token(members[0], priority: priority).opacity(Self.highlightOpacity)
            return HighlightRun(range: span.range, color: HighlightPlatformColor(tint).cgColor,
                                words: Self.words(of: members, in: text),
                                switchOff: { [onDisable] in members.forEach { onDisable?($0) } },
                                switchOn: onEnable.map { enable in { members.reversed().forEach(enable) } },
                                locks: members.filter(\.hidesFromClaude).compactMap {
                                    HighlightRules.nsRange($0.range, in: text).map { $0.location - span.range.location }
                                })
        }
    }

    /// The tokens that can be drawn on this text: not superseded, in order, not overlapping, inside it.
    static func drawable(_ tokens: [QuickAddToken], in text: String) -> [QuickAddToken] {
        var result: [QuickAddToken] = []
        for token in tokens.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard !token.isSuperseded, token.range.upperBound <= text.endIndex, !token.range.isEmpty,
                  result.last.map({ $0.range.upperBound <= token.range.lowerBound }) ?? true else { continue }
            result.append(token)
        }
        return result
    }

    /// The words a box covers, as typed: "tom 4".
    static func words(of box: [QuickAddToken], in text: String) -> String {
        guard let first = box.first, let last = box.last, first.range.lowerBound <= last.range.upperBound,
              last.range.upperBound <= text.endIndex else { return box.map(\.text).joined(separator: " ") }
        return String(text[first.range.lowerBound..<last.range.upperBound])
    }

    // MARK: Boxes (internal for the tests)

    /// Which box each of `tokens` (drawable, in order) belongs to: neighbours of the same colour with only
    /// spaces between them share one (George, 2026-11-04: "[tom] [4]" should be "[tom 4]"). Numbered from 0
    /// in order; a word, an overridden phrase or another colour between two tokens starts a new box.
    static func groups(_ tokens: [QuickAddToken], in text: String, priority: Priority) -> [Int] {
        var groups: [Int] = []
        for (index, token) in tokens.enumerated() {
            guard let previous = groups.last else { groups.append(0); continue }
            let before = tokens[index - 1]
            let gap = before.range.upperBound <= token.range.lowerBound && token.range.lowerBound <= text.endIndex
                ? text[before.range.upperBound..<token.range.lowerBound] : "x"
            let joins = gap.allSatisfy { $0.isWhitespace && !$0.isNewline }
                && PopoutTint.token(before, priority: priority) == PopoutTint.token(token, priority: priority)
            groups.append(joins ? previous : previous + 1)
        }
        return groups
    }

    /// Token indices per group, in order.
    static func members(of groups: [Int]) -> [[Int]] {
        var members: [[Int]] = []
        for (index, group) in groups.enumerated() {
            if group < members.count { members[group].append(index) } else { members.append([index]) }
        }
        return members
    }

    /// One highlight box's stretch of the title: its tokens, and the text from the first one's start to the
    /// last one's end (spaces between included), in the text view's UTF-16 offsets. Where the box is drawn,
    /// line by line, is the text view's layout (`HighlightGeometry.pieces`).
    struct Span: Equatable {
        /// Indices into the drawable tokens.
        var tokens: [Int]
        var range: NSRange
    }

    /// The boxes' spans for `tokens` (drawable, in order) in `text`.
    static func spans(_ tokens: [QuickAddToken], in text: String, priority: Priority) -> [Span] {
        members(of: groups(tokens, in: text, priority: priority)).compactMap { indices in
            guard let first = indices.first, let last = indices.last,
                  tokens[first].range.lowerBound <= tokens[last].range.upperBound,
                  let range = HighlightRules.nsRange(tokens[first].range.lowerBound..<tokens[last].range.upperBound, in: text)
            else { return nil }
            return Span(tokens: indices, range: range)
        }
    }
}

/// The owner's ask to put the caret at `offset` (UTF-16) with its next text; `serial` tells a new ask from one already
/// applied (brief 175: after a pick from the reminder list the caret sits after the phrase's space).
struct HighlightCaretRequest: Equatable {
    var offset: Int
    var serial: Int
}

/// The owner's ask to put `text` in at the caret, over a selection (quick add's "Paste", brief 237); `serial` tells a new ask from one
/// already applied.
struct HighlightInsertion: Equatable {
    var text: String
    var serial: Int
    /// Several lines are the owner's to ask about first (`TokenHighlightField.onLines`).
    var asksAboutLines = true

    /// On one line, as it goes in between `before` and `after`: with a space where two words would run into one.
    func words(before: Character?, after: Character?) -> String {
        var words = TitleReturn.singleLine(text, before: before, after: after)
        func isOfAWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        if isOfAWord(before), isOfAWord(words.first) { words = " " + words }
        if isOfAWord(after), isOfAWord(words.last) { words += " " }
        return words
    }
}

/// Return typed into a one-line title (the quick-add field and the editor's title, both vertical fields that
/// take it as a line break). iPhone and iPad (brief 36, George: "only allow task confirmation via the
/// Confirm task button"): the typed break is dropped and the title stays exactly as it was. The Mac: Return
/// confirms, as before. A pasted line break becomes a space either way (`TaskLimits.singleLine`).
enum TitleReturn {
    struct Outcome: Equatable {
        var text: String
        var submits: Bool
    }

    #if os(macOS)
    static let returnSubmits = true
    #else
    static let returnSubmits = false
    #endif

    /// What the field's text becomes after a change from `old` to `new`; nil when `new` has no line break.
    static func resolve(old: String, new: String, returnSubmits: Bool = returnSubmits) -> Outcome? {
        guard new.contains(where: \.isNewline) else { return nil }
        if returnSubmits { return Outcome(text: TaskLimits.singleLine(new), submits: true) }
        if isTypedReturn(old: old, new: new) { return Outcome(text: old, submits: false) }
        return Outcome(text: TaskLimits.singleLine(new), submits: false)
    }

    /// `new` is `old` with one line break put in somewhere: the Return key, not a paste.
    private static func isTypedReturn(old: String, new: String) -> Bool {
        let before = Array(old), after = Array(new)
        guard after.count == before.count + 1 else { return false }
        let i = zip(before, after).prefix { $0 == $1 }.count
        return after[i].isNewline && after[(i + 1)...].elementsEqual(before[i...])
    }
}
