#if os(iOS)
import UIKit
#else
import AppKit
#endif

// A word the keyboard only offers (round 45; review 247 found it in descriptions, and titles had it too).
//
// iOS and macOS offer the rest of a word in gray after the caret, and it stands in the text view as if it were typed. It is marked text, as the
// letters are that an input method composes, but the caret stands before it: nobody has written it. So
// - what a card holds, saves and reads phrases in is `typedText`;
// - what the owner changes goes over an offer, and a key does over one what it does without it (`dropOffer` first).
// Composed letters (Japanese, an accent on its way) have the caret in them or after them. They are the person's: told as they stand, never
// disturbed, and every key is the input method's first (`isComposingLetters`).

#if os(iOS)
extension UITextView {
    /// Where an offered word stands; nil without one.
    var offer: NSRange? {
        guard let marked = markedTextRange, !marked.isEmpty, let caret = selectedTextRange, caret.isEmpty,
              compare(caret.start, to: marked.start) == .orderedSame else { return nil }
        return NSRange(location: offset(from: beginningOfDocument, to: marked.start), length: offset(from: marked.start, to: marked.end))
    }

    var isOffered: Bool { offer != nil }
    var isComposingLetters: Bool { markedTextRange != nil && !isOffered }
    /// The text without a word that is only offered.
    var typedText: String { offer.map { (text as NSString).replacingCharacters(in: $0, with: "") } ?? text }

    func dropOffer() { setMarkedText("", selectedRange: NSRange(location: 0, length: 0)) }
}
#else
extension NSTextView {
    /// Where an offered word stands; nil without one.
    var offer: NSRange? {
        let marked = markedRange()
        return marked.length > 0 && selectedRange() == NSRange(location: marked.location, length: 0) ? marked : nil
    }

    var isOffered: Bool { offer != nil }
    var isComposingLetters: Bool { hasMarkedText() && !isOffered }
    /// The text without a word that is only offered.
    var typedText: String { offer.map { (string as NSString).replacingCharacters(in: $0, with: "") } ?? string }

    func dropOffer() {
        setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }
}
#endif

extension HighlightRules {
    /// The boxes as they stand in the text view: the owner counts them in the words that are typed, and an offered word stands among those.
    static func placed(_ runs: [HighlightRun], around offer: NSRange?) -> [HighlightRun] {
        guard let offer else { return runs }
        return runs.map { run in
            guard run.range.location >= offer.location else { return run }
            var run = run
            run.range.location += offer.length
            return run
        }
    }
}
