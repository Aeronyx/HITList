import Foundation

// A spoken title begins with a capital (brief 195; brief 189's review found it): "Task, tomorrow call mom" reached the
// parser as "Tomorrow call mom" (`SpokenTask` gives the sentence its capital) and came out "call mom", the capital gone
// with "Tomorrow". The ring's road (`StreamInbox`) gives the parser the text with the title's first letter a capital, so
// the task, and the note written before its save, are "Call mom". A typed title is never recapitalised: on the card only
// the microphone's words come this way (`SpeechListener`, brief 237).
extension QuickAddParser {
    /// `text` with the first letter of the title this parser gives it in capitals, when that letter is lower case and the
    /// title's first word has no capitals of its own ("iPhone case" stays); otherwise `text` as it is. Nothing else
    /// changes: where the capital would change the reading (a phrase, a highlight, a date), `text` is kept.
    public func capitalizingTitle(in text: String) -> String {
        let reading = parse(text)
        guard let first = reading.title.first, first.isLowercase,
              !reading.title.prefix(while: { !$0.isWhitespace }).dropFirst().contains(where: \.isUppercase) else { return text }
        let upper = String(first).uppercased()
        guard upper.count == 1, upper.utf8.count == String(first).utf8.count else { return text }
        let live = reading.tokens.filter { !$0.isSuperseded }
        // The title's first letter in the text: the first letter of a word outside every phrase that still stands.
        for word in Self.words(in: text) where !live.contains(where: { $0.range.contains(word.range.lowerBound) }) {
            guard let index = text[word.range].firstIndex(where: { $0.isLetter || $0.isNumber }) else { continue }
            guard text[index] == first else { return text }
            var capital = text
            capital.replaceSubrange(index...index, with: upper)
            var check = parse(capital)
            guard check.title == upper + reading.title.dropFirst() else { return text }
            check.title = reading.title
            return check == reading ? capital : text
        }
        return text
    }
}
