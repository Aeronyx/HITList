import Foundation

/// Whether what somebody said names a thing: by its words, never by letters in the middle of one. Search finds "tea" in "Call the team",
/// and a person looks at what it found; Siri does what was asked to the only thing it finds, and asks nothing (round 45).
public enum SaidName {
    /// Every word that was said is a word of `name`, wherever it stands. One of several may be said for all of them, and the other way
    /// round: "bill" is "Pay the bills".
    public static func isSaid(_ said: String, of name: String) -> Bool {
        let asked = words(in: said), there = words(in: name)
        return !asked.isEmpty && asked.allSatisfy { word in there.contains { isSame($0, word) } }
    }

    /// The system's own words, so that Japanese, which leaves no room between them, has some too.
    private static func words(in text: String) -> [String] {
        let text = text.folding(options: TaskOrdering.searchOptions, locale: nil)
        var words: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            if let word { words.append(word) }
        }
        return words
    }

    private static func isSame(_ a: String, _ b: String) -> Bool { a == b || isMore(a, than: b) || isMore(b, than: a) }

    /// "bills" of "bill", "boxes" of "box", "groceries" of "grocery", "Sam's" of "Sam".
    private static func isMore(_ longer: String, than word: String) -> Bool {
        let endings: [String] = ["s", "es", "'s", "’s"]
        for ending in endings where longer == "\(word)\(ending)" { return true }
        guard word.hasSuffix("y") else { return false }
        let stem = String(word.dropLast())
        return longer == "\(stem)ies"
    }
}
