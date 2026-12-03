import Foundation

/// What a capture said to the Stream ring, or a phrase Siri heard, becomes before the quick-add parser reads it
/// (brief 176). Speech arrives as a sentence: "Task: call the dentist tomorrow at 9am p2." The parser wants the card's
/// words: "Call the dentist tomorrow at 9am p2".
///
/// - Trimmed.
/// - One leading "Task", "To do", "Todo", "New task", "Add", "HITList" or "Hit list" dropped when a ":", "," or a dash
///   follows it ("Task: …", "Hit list, …", "Todo - …"); a dash only with a space after it, so "Add-on" stays.
/// - One trailing "." or "!" dropped (never "?": a question can be the task).
/// - The first letter a capital, unless the first word has capitals of its own ("iPhone case").
/// - Nil when nothing is left.
///
/// With Settings → Stream Ring → "Only captures that start with 'Task'" on, a capture counts only when its first word is
/// "Task" (any case, with or without the punctuation after it: speech gives "Task, …", "Task. …" and "Task …"), and
/// that word is dropped; every other capture stays in Stream (`text(from:onlyStartingWithTask:)` is nil).
///
/// Siri's answer to "What's the task?" (brief 189, `text(fromSiri:)`) drops one leading "Tars" only when a mark follows it
/// ("Tars, call the dentist"); otherwise it reads as above.
public enum SpokenTask {
    /// The words a capture may start with to address the list, longest first so "New task" wins over "Task"'s turn.
    public static let leads = ["new task", "hit list", "hitlist", "to-do", "to do", "todo", "task", "add"]

    /// The text for the parser, or nil when nothing is left.
    public static func text(from capture: String) -> String? {
        finish(droppingLead(capture[...].trimmed))
    }

    /// The word Siri knows HITList by besides its own name (the Info.plist's `INAlternativeAppNames`, brief 189: George's
    /// "Tars can be like an easter egg"), as speech writes it, longest first: the relay's spellings of TARS
    /// (`relay/stream-inbox/worker.js`). "T.A.R.S." is "t.a.r.s" with its own last dot as the mark. Not "Task": Siri
    /// doesn't know the app by it, and a leading "Task" is read as 0.9.21 read it (`leads`). Not "Jarvis": a person's name.
    public static let ringWords = ["t.a.r.s", "tar's", "tar’s", "tars", "tarz"]
    /// What may come before a ring word ("Hey Tars, …"), as the relay takes it: counted only with the word and its mark.
    static let greetings = ["okay", "hey", "ok", "hi"]

    /// Siri's answer to "What's the task?" (brief 189, round 1 of its review). The same road serves typed Shortcuts,
    /// Spotlight and the Action button, and a real title may start with the word ("Tars costume for Halloween"), so the
    /// rule is narrow, and a wrong title is worse than a word left in:
    ///
    /// - A leading "Tars" (its spellings), with "Hey", "Hi", "OK" or "Okay" before it or not, is dropped only when a mark
    ///   follows it: "," ":" ";" straight after the word, or "." "!" or a dash with a space (or the end) after it ("Tars,
    ///   call the dentist", "TARS: pay rent", "Tars. Pick up the kids"). "Tars !30m stretch" keeps its word.
    /// - One lead only: after "Tars" nothing more is dropped ("Tars, to do: buy milk" → "To do: buy milk").
    /// - Otherwise, and when nothing follows the word and its mark ("Tars,", "Tars."), it is `text(from:)` exactly, as
    ///   0.9.21 read it: "Tars call the dentist" keeps "Tars"; "Task: buy milk" is "Buy milk" and "Task force agenda"
    ///   keeps its word, as before.
    public static func text(fromSiri answer: String) -> String? {
        if let rest = afterRingWord(answer[...].trimmed), let text = finish(rest) { return text }
        return text(from: answer)
    }

    /// The rest after a leading ring word and its mark (and a greeting before it); nil when the answer doesn't start so.
    static func afterRingWord(_ text: Substring) -> Substring? {
        if let rest = afterMarkedRingWord(text) { return rest }
        // A greeting is a word of its own: a "," "!" or a space follows it ("Hitars, …" is no greeting).
        guard let greeting = greetings.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        var rest = text.dropFirst(greeting.count)
        guard let after = rest.first, after == "," || after == "!" || after.isWhitespace else { return nil }
        if after == "," || after == "!" { rest = rest.dropFirst() }
        return afterMarkedRingWord(rest.trimmed)
    }

    /// The rest after a ring word that a mark follows ("Tars, …"), or nil. The mark is the word's end, so "Tarsier",
    /// "Tars2" and "Tars's" are never a ring word.
    static func afterMarkedRingWord(_ text: Substring) -> Substring? {
        guard let word = ringWords.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        let afterWord = text.dropFirst(word.count)
        guard let mark = afterWord.first else { return nil }
        let rest = afterWord.dropFirst()
        switch mark {
        case ",", ":", ";":
            return rest.trimmed
        case ".", "!", "-", "–", "—":
            // "Tars. Pick up…" and "Tars— buy milk", never "Tars-buy milk" or "Tars !30m" (a space before it).
            guard rest.first?.isWhitespace ?? true else { return nil }
            return rest.trimmed
        default:
            return nil
        }
    }

    /// The first letter a capital, unless the first word has capitals of its own ("iPhone case"): `text(from:)`'s rule,
    /// for a title the parser has taken its words out of ("Tars, tomorrow call mom" → "call mom" → "Call mom").
    public static func capitalized(_ title: String) -> String {
        guard let first = title.first, first.isLowercase else { return title }
        let firstWord = title.prefix { !$0.isWhitespace }
        guard !firstWord.dropFirst().contains(where: \.isUppercase) else { return title }
        // A letter whose capital is more than one letter stays as said ("ß" would open the title "SS", "ﬁ" "FI").
        let capital = first.uppercased()
        guard capital.count == 1 else { return title }
        return capital + title.dropFirst()
    }

    /// Whether the capture's first word is "Task".
    public static func startsWithTask(_ capture: String) -> Bool {
        afterTaskWord(capture[...]) != nil
    }

    /// The text for the parser under the rule: with `onlyStartingWithTask`, nil for a capture that doesn't start with
    /// "Task" (it is left in Stream) and the rest of one that does; without it, `text(from:)`.
    public static func text(from capture: String, onlyStartingWithTask: Bool) -> String? {
        guard onlyStartingWithTask else { return text(from: capture) }
        guard let rest = afterTaskWord(capture[...]) else { return nil }
        return finish(rest)
    }

    // MARK: - The steps

    /// One lead word and the mark after it, or the text as it was.
    static func droppingLead(_ text: Substring) -> Substring {
        for lead in leads {
            guard text.count > lead.count, text.prefix(lead.count).lowercased() == lead else { continue }
            let afterSpaces = text.dropFirst(lead.count).drop { $0 == " " }
            guard let mark = afterSpaces.first else { continue }
            let rest = afterSpaces.dropFirst()
            switch mark {
            case ":", ",":
                return rest.trimmed
            case "-", "–", "—":
                // "Todo - buy milk" and "Todo – buy milk", never "Add-on".
                guard rest.isEmpty || rest.first?.isWhitespace == true else { continue }
                return rest.trimmed
            default:
                continue
            }
        }
        return text
    }

    /// The rest after a first word "Task": its mark (":", ",", ".", ";" or a dash) and spaces dropped; nil when the
    /// first word is something else ("Tasks", "Taskbar", "Add").
    static func afterTaskWord(_ text: Substring) -> Substring? {
        let trimmed = text.trimmed
        guard trimmed.prefix(4).lowercased() == "task" else { return nil }
        let rest = trimmed.dropFirst(4)
        guard let next = rest.first else { return rest }
        guard !(next.isLetter || next.isNumber || next == "'" || next == "’") else { return nil }
        var after = rest.drop { $0 == " " }
        if let mark = after.first, ":,.;-–—".contains(mark) { after = after.dropFirst() }
        return after.trimmed
    }

    /// One trailing "." or "!" off, the first letter a capital, nil when empty.
    static func finish(_ text: Substring) -> String? {
        var text = text.trimmed
        if let last = text.last, last == "." || last == "!" { text = text.dropLast().trimmed }
        guard let first = text.first else { return nil }
        let firstWord = text.prefix { !$0.isWhitespace }
        let hasOwnCapitals = firstWord.dropFirst().contains { $0.isUppercase }
        guard first.isLowercase, !hasOwnCapitals else { return String(text) }
        return first.uppercased() + text.dropFirst()
    }
}

private extension Substring {
    var trimmed: Substring {
        let start = firstIndex { !$0.isWhitespace } ?? endIndex
        let end = lastIndex { !$0.isWhitespace }.map { index(after: $0) } ?? start
        return self[start..<Swift.max(start, end)]
    }
}
