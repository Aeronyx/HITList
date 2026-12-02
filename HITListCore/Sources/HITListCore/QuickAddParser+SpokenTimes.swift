import Foundation

// A time of day said in words is a time (brief 185, George 2026-12-01: "I said 'tomorrow at four' to my Stream ring and it
// got the 'Tomorrow' part but it didn't give the task a time, it just wrote 'at four'"). Speech writes small numbers as
// words; the parser read "at 4" and never "at four".
//
// How: before the words are read, each time said in words is swapped for the digits that say the same ("at four thirty"
// is read as "at 4:30"), the words as typed kept for the highlight and the title. Every rule about a time typed in digits
// (the open hour, "tonight at 12", a reminder's clock, "!at 5pm") then holds for the words without being written twice.
//
// The forms, hours one to twelve and minutes in words:
//   at four, at four thirty, at four fifteen, at four oh five, at four forty-five, at four forty five, at four-thirty
//   four pm, four p.m., four PM, four thirty pm (am or pm makes it a time without "at")        as "4 pm", "4:30 pm"
//   four o'clock, at four o'clock                                                               as "at 4"
//   half past four, quarter past four, a quarter to five, with "at" or without                 as "at 4:30", "at 4:45"
//
// When the words are a time, so that a name or a count never is ("Dinner at Five Guys", "Stay at Four Seasons", "at one
// point", "look at three options", "Chapter four"):
//   1. Something makes them one: "at" before them, am or pm or o'clock after them, or "past" or "to" in them. A number
//      word on its own is never read ("four", "see four people", "standup tom nine").
//   2. No word of them has a capital in the middle of a sentence ("Lunch at One" is a name); at the start of the text or
//      after ".", "!", "?" or ":" a capital is the sentence's.
//   3. With am or pm, nothing more. Otherwise what follows them is one of: the end of the text; a mark ending their last
//      word, or a dash; a part of the day ("in the morning", "in the afternoon", "in the evening", "this afternoon"); a day
//      or date the parser reads ("tomorrow", "on friday", "next week"); another phrase it reads (a priority, a Group, a
//      label, a reminder, a repeat, a time); or a joining word: with, for, to, and, about, then, at, before, please ("to"
//      not before a number: "at nine to five", "at two to three" are spans, and "at ten to five" may be one).
//   4. Not the sayings that pass that rule: "be at one with it" (be, feel, become before "at one with"), "at one and the
//      same time", and the shop "seven eleven" (without am or pm).
// What the rule misses ("at four sharp", "ten past four", "at FOUR") stays words: a wrong time on a task that had none
// is worse than a time missed.
extension QuickAddParser {
    /// One time said in words: the words it takes (by index; "at" before it is not one of them) and what the parser reads
    /// in their place, in order, each with the words as said that it covers (together, all of `range`).
    struct SpokenTime: Equatable {
        struct StandIn: Equatable {
            /// The digits read instead, lowercased as the parser's words are ("4:30", "at", "!4"), with the marks that
            /// ended the words.
            var lower: String
            var covers: Range<Int>
        }
        var range: Range<Int>
        var standIns: [StandIn]
    }

    /// The times said in words in `said` (the words as typed, any case), left to right.
    func spokenTimes(in said: [String]) -> [SpokenTime] {
        let lowers = said.map { $0.lowercased() }
        // Most texts hold no number word: nothing to look at.
        guard lowers.contains(where: { Self.mayStartSpokenTime(Self.plain($0)) }) else { return [] }
        var found: [SpokenTime] = []
        var i = 0
        while i < said.count {
            if let time = spokenTime(said, lowers, at: i) {
                found.append(time)
                i = time.range.upperBound
            } else {
                i += 1
            }
        }
        return found
    }

    /// The words as typed with each time said in words made one word (several, where an "at" stands in), whose
    /// lowercased form is the digits (`spokenTimes`).
    func readingSpokenTimes(_ words: [Word], in input: String) -> [Word] {
        let times = spokenTimes(in: words.map(\.text))
        guard !times.isEmpty else { return words }
        var out: [Word] = []
        var k = 0
        for time in times {
            out.append(contentsOf: words[k..<time.range.lowerBound])
            for standIn in time.standIns {
                let range = words[standIn.covers.lowerBound].range.lowerBound..<words[standIn.covers.upperBound - 1].range.upperBound
                out.append(Word(text: String(input[range]), lower: standIn.lower, range: range))
            }
            k = time.range.upperBound
        }
        out.append(contentsOf: words[k...])
        return out
    }

    /// `said` (words as typed) lowercased with each time said in words in digits, and for each word read, the index of the
    /// last word as said that it covers: for a reminder's words read outside the parser (`ReminderPhrase(token:)`, the "!"
    /// list's phrase).
    static func readingSpokenTimes(_ said: [String]) -> (words: [String], lastSaid: [Int]) {
        var words: [String] = []
        var lastSaid: [Int] = []
        var k = 0
        for time in QuickAddParser().spokenTimes(in: said) {
            for j in k..<time.range.lowerBound { words.append(said[j].lowercased()); lastSaid.append(j) }
            for standIn in time.standIns { words.append(standIn.lower); lastSaid.append(standIn.covers.upperBound - 1) }
            k = time.range.upperBound
        }
        for j in k..<said.count { words.append(said[j].lowercased()); lastSaid.append(j) }
        return (words, lastSaid)
    }

    // MARK: - One time

    private func spokenTime(_ said: [String], _ lowers: [String], at i: Int) -> SpokenTime? {
        let first = lowers[i]
        let hasAt = first == "at" || first == "!at"
        let start = hasAt ? i + 1 : i
        // "!four pm", "!half past four": the "!" of a reminder typed in front of the words.
        let bang = !hasAt && first.hasPrefix("!") && !first.hasPrefix("!!")
        guard start < said.count, let body = Self.spokenBody(lowers, at: start, dropBang: bang) else { return nil }
        let end = body.end
        // am or pm after the words, as the parser reads them after digits ("4 pm", "4 p.m.", "4 p. m.").
        let meridiem = body.punctuated || body.oclock ? nil : DateExpressionParser.meridiem(in: lowers, at: end)
        // 1. Something makes them a time.
        guard hasAt || meridiem != nil || body.oclock || body.pastTo else { return nil }
        // 2. A capital in the middle of a sentence is a name.
        for k in start..<end where Self.isMidSentence(said, k) {
            let word = said[k].hasPrefix("!") ? String(said[k].dropFirst()) : said[k]
            if word.contains(where: \.isUppercase) { return nil }
        }
        // 4. The sayings.
        let before = i > 0 ? Self.plain(lowers[i - 1]) : nil
        if !body.pastTo, body.hour == 1, body.minute == 0, !body.punctuated, meridiem == nil {
            let next = end < lowers.count ? Self.plain(lowers[end]) : nil
            if hasAt, next == "with", let before, Self.beingWords.contains(before) { return nil }
            if next == "and", end + 2 < lowers.count, Self.plain(lowers[end + 1]) == "the", Self.plain(lowers[end + 2]) == "same" {
                return nil
            }
        }
        if body.sevenEleven, meridiem == nil { return nil }
        // 3. What follows, unless am or pm said it is a time.
        if meridiem == nil, !follows(said, lowers, at: end) { return nil }
        let digits = body.minute == 0 && !body.pastTo ? "\(body.hour)" : String(format: "%d:%02d", body.hour, body.minute)
        let marks = String(lowers[body.end - 1].reversed().prefix(while: { Self.marks.contains($0) }).reversed())
        let prefix = bang ? "!" : ""
        var standIns: [SpokenTime.StandIn]
        if hasAt || meridiem != nil {
            standIns = [.init(lower: prefix + digits + marks, covers: start..<body.end)]
        } else {
            // No "at" was said: one stands in, so the hour is the open hour "at 4" is.
            let split = body.oclock ? start + 1 : body.hourIndex
            standIns = [.init(lower: prefix + "at", covers: start..<split), .init(lower: digits + marks, covers: split..<body.end)]
        }
        return SpokenTime(range: start..<body.end, standIns: standIns)
    }

    /// Rule 3: what stands at `words[k]` lets the words before it be a time.
    private func follows(_ said: [String], _ lowers: [String], at k: Int) -> Bool {
        guard k < lowers.count else { return true }
        if ReminderPhrase.endsClause(said[k - 1]) || ["-", "–", "—"].contains(said[k]) { return true }
        let next = Self.plain(lowers[k])
        let after = k + 1 < lowers.count ? Self.plain(lowers[k + 1]) : nil
        if Self.joiningWords.contains(next) {
            // "at nine to five", "at two to three": a span, or "ten to five" said the other way.
            if next == "to", let after, Self.hourWords[after] != nil || Int(after) != nil { return false }
            return true
        }
        // A part of the day: "in the afternoon", "this morning".
        let parts: Set<String> = ["morning", "afternoon", "evening", "night"]
        if next == "in", after == "the", k + 2 < lowers.count, parts.contains(Self.plain(lowers[k + 2])) { return true }
        if next == "this", let after, parts.contains(after) { return true }
        // A day or date, or another phrase the parser reads.
        if matchDateOrStart(lowers, at: k) != nil || startsPhrase(lowers, at: k) { return true }
        return Self.spokenPriority(lowers, at: k) != nil
    }

    // MARK: - The words

    struct SpokenBody {
        var hour: Int
        var minute: Int
        /// One past the last word.
        var end: Int
        /// The hour's word ("four" in "half past four").
        var hourIndex: Int
        var oclock = false
        var pastTo = false
        /// The last word ends in a mark: nothing after it belongs to the time.
        var punctuated = false
        /// "seven eleven": the shop, said as a time.
        var sevenEleven = false
    }

    /// The hour and minute said in words at `words[s]` (lowercased): "four", "four thirty", "four-thirty", "four oh five",
    /// "four forty five", "four o'clock", "half past four", "a quarter to five".
    static func spokenBody(_ words: [String], at s: Int, dropBang: Bool = false) -> SpokenBody? {
        func word(_ k: Int) -> String? {
            guard k < words.count else { return nil }
            let w = plain(words[k])
            return k == s && dropBang ? String(w.dropFirst()) : w
        }
        func punctuated(_ k: Int) -> Bool { words[k].last.map { marks.contains($0) } ?? false }
        // "half past four", "quarter past four", "a quarter to five"
        var k = s
        if word(k) == "a", word(k + 1) == "quarter", !punctuated(k) { k += 1 }
        if let part = word(k), part == "quarter" || part == "half", !punctuated(k), let way = word(k + 1),
           way == "past" || (way == "to" && part == "quarter"), !punctuated(k + 1), let named = word(k + 2).flatMap({ hourWords[$0] }) {
            var body = SpokenBody(hour: named, minute: part == "half" ? 30 : 15, end: k + 3, hourIndex: k + 2, pastTo: true,
                                  punctuated: punctuated(k + 2))
            if way == "to" { body.hour = named == 1 ? 12 : named - 1; body.minute = 45 }
            return body
        }
        guard let first = word(s) else { return nil }
        let parts = first.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let hour = hourWords[parts[0]] else { return nil }
        // "four-thirty", "four-forty-five", "four-oh-five"
        if parts.count > 1 {
            guard let minute = minute(Array(parts.dropFirst())) else { return nil }
            return SpokenBody(hour: hour, minute: minute, end: s + 1, hourIndex: s, punctuated: punctuated(s))
        }
        var body = SpokenBody(hour: hour, minute: 0, end: s + 1, hourIndex: s, punctuated: punctuated(s))
        guard !body.punctuated else { return body }
        // "four forty five", "four oh five"
        if let a = word(s + 1), let b = word(s + 2), !punctuated(s + 1), let minute = minute([a, b]) {
            body.minute = minute; body.end = s + 3; body.punctuated = punctuated(s + 2)
        } else if let a = word(s + 1), let minute = minute(a.split(separator: "-").map(String.init)) {
            body.minute = minute; body.end = s + 2; body.punctuated = punctuated(s + 1)
            body.sevenEleven = hour == 7 && a == "eleven"
        } else if let a = word(s + 1), ["o'clock", "o\u{2019}clock", "oclock"].contains(a) {
            body.oclock = true; body.end = s + 2; body.punctuated = punctuated(s + 1)
        }
        return body
    }

    /// The minutes said in words: "thirty", "fifteen", "forty five" (or its parts from "forty-five"), "oh five".
    static func minute(_ parts: [String]) -> Int? {
        switch parts.count {
        case 1:
            return teenWords[parts[0]] ?? tensWords[parts[0]]
        case 2:
            if ["oh", "o"].contains(parts[0]), let one = oneWords[parts[1]] { return one }
            if let tens = tensWords[parts[0]], let one = oneWords[parts[1]] { return tens + one }
            return nil
        default:
            return nil
        }
    }

    /// A word lowercased without the marks after it.
    static func plain(_ word: String) -> String {
        var w = word
        while let last = w.last, marks.contains(last) { w.removeLast() }
        return w
    }

    /// `said[k]` is in the middle of a sentence: not the first word, and the word before it does not end one.
    static func isMidSentence(_ said: [String], _ k: Int) -> Bool {
        guard k > 0, let last = said[k - 1].last else { return false }
        return !".!?:".contains(last)
    }

    /// A word that may open a time said in words.
    static func mayStartSpokenTime(_ word: String) -> Bool {
        let w = word.hasPrefix("!") ? String(word.dropFirst()) : word
        return hourWords[String(w.split(separator: "-").first ?? "")] != nil || w == "half" || w == "quarter"
    }

    static let marks: Set<Character> = [",", ".", ";", ":", "!", "?"]
    static let hourWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                            "ten": 10, "eleven": 11, "twelve": 12]
    static let oneWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
    static let teenWords = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                            "seventeen": 17, "eighteen": 18, "nineteen": 19]
    static let tensWords = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50]
    /// Rule 3's joining words: after them the sentence goes on with the task ("at four with Sam", "at four to plan").
    static let joiningWords: Set<String> = ["with", "for", "to", "and", "about", "then", "at", "before", "please"]
    /// Before "at one with": "be at one with it", "feel at one with the world".
    static let beingWords: Set<String> = ["be", "is", "am", "are", "was", "were", "been", "being", "feel", "feels", "felt",
                                          "feeling", "become", "becomes", "became", "becoming"]
}
