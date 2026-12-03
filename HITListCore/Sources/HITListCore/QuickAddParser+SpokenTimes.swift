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
//   at four, at four thirty, at four fifteen, at four oh five (or "o five"), at four forty-five, at four forty five,
//   at four-thirty                                                                              as "at 4", "at 4:30"
//   four pm, four p.m., four PM, four thirty pm                                                 as "4 pm", "4:30 pm"
//   four o'clock, at four o'clock                                                               as "at 4"
//   half past four, quarter past four, a quarter to five, with "at" or without                 as "at 4:30", "at 4:45"
//
// When the words are a time, so that a name, a count, a score or a price never is (brief 185, three rounds of review):
//   1. Something makes them one: "at" before them, am or pm or o'clock after them, or "past" or "to" in them; or,
//      opening the text or a sentence, minutes after the hour (4d). A number word on its own is never read ("four", "see
//      four people", "standup tom nine", "Four people for dinner").
//   2. No word of them has a capital in the middle of a sentence ("Lunch at One" is a name); at the start of the text or
//      after ".", "!", "?" or ":" a capital is the sentence's. A text with no lower-case letter at all has no names.
//   3. Not after these words:
//      - o'clock, am or pm or past/to with no "at", after a determiner or a possessive (the, a, an, my, your, his, her,
//        our, their, this, that, next, each, every): "move my four o'clock", "the one PM candidate";
//      - "at" after a word that makes the number a count, a score or a price (look, looking, looked, tied, leading,
//        trailing, sell, sold, priced, capped): "look at two", "tied at two";
//      - an oven's temperature: an hour from two to five with minutes of twenty-five or fifty, after bake, baked, roast,
//        roasted, broil, broiled, preheat, preheated (not after a determiner: "the roast" is a thing) or "oven", in the
//        same clause with at most three words between ("Bake the cookies at three fifty", "set the oven at four twenty
//        five").
//   4. What follows them:
//      a. With "at", or past/to, where they open the text or a sentence ("At four call the dentist"), or come right after
//         a day, date or repeat that does ("Tomorrow at four call the dentist", "Every day at one take vitamins"):
//         anything, but a number (word or digits); a saying's noun (point, time, go, once, first, stage, of, or, a, an,
//         the, end, glance, sitting, percent, remove, step, am, seasons, guys, flags); the narrowed "and" and "at" of 4c; a unit the parser
//         reads ("at six months"); old, each, per, dollar, pound, mile, people, side, level; a street's word as the word
//         after next ("tomorrow at five Main Street"); and, only where the time itself opens the text or a sentence, a
//         plural noun ("At three locations"), a capitalised one only when the word after it has a capital too ("at four
//         Corners Pizza"; "At one James lunch" is read).
//      b. With am or pm, where they open the text or a sentence or come right after a day: anything.
//      c. Anywhere else, one of: the end of the text; a mark ending their last word, or a dash; a word with no letter
//         or digit in it ("&", "🎉", "…") or one that opens with "("; a phrase switched off where it stands (the card's
//         tap); "in the morning/afternoon/evening/night", "this morning/afternoon/evening"; a day or date the parser
//         reads; another phrase it reads (a priority, "priority one", a Group, a label, a reminder, a repeat, a time,
//         counts said in words included); "sharp" with one of these or the end after it; "or so"; "if"; or a joining
//         word: with, for, to, and, about, then, at, before, please. "to" not before a number ("at nine to five", "at two
//         to three"); "and" not before a number, "a half", "under", "up" or "over"; "at" not before "once" or "a time".
//      d. (brief 195) A bare hour and its minutes with no "at", am, pm or o'clock, opening the text or a sentence ("Five
//         thirty tomorrow pick up the kids"): a day or another phrase right after them, and nothing else: never a word
//         ("Four thirty call the bank", "One twenty page report", "Three fifty for parking"), never the end of the text,
//         a mark or a dash ("Four fifty, stamps tomorrow" is a price, "Ten fifteen, call Sam tomorrow" keeps its day and
//         not its time; review round 2). One word ("Four-thirty") leaves no word for the digits after the "at" that
//         stands in: no reading (`isWhole`).
//      e. (brief 195) O'clock with no "at", opening the text or a sentence or after a leading day: as in 4c, or as in 4a
//         where a day or repeat the parser reads stands elsewhere in the text ("Four o'clock dentist tomorrow"); never
//         before shadow, flowers, news or somewhere ("Five o'clock shadow trim tomorrow"). "Nine o'clock standup", with
//         no day, is not read.
//   5. Never the sayings: "at one with" after be, is, am, are, was, were, been, being, feel(s), felt, feeling, become(s),
//      became, becoming or a contraction ("I'm", "he's", "we're"), or opening the text or a sentence ("At one with nature");
//      "at one and the same"; "am I" after the hour; the shop "seven eleven" or "seven-eleven" without am or pm.
// What the rule misses ("ten past four", "at sixteen hundred", "gas at three fifty" read as 15:50) is listed in the
// report: a wrong time on a task that had none is worse than a time missed.
//
// And a count in words right before its unit reads as its digits (the second round): a repeat's interval ("every two
// weeks", "every six months"), a time from now ("in fifteen minutes", "in two hours"), a reminder's lead ("remind me
// thirty minutes before", "!thirty minutes before"). One to twelve, fifteen, twenty, thirty, forty-five (or "forty
// five"), sixty, ninety.
extension QuickAddParser {
    /// One time or count said in words: the words it takes (by index; "at" before a time is not one of them) and what
    /// the parser reads in their place, in order, each with the words as said that it covers (together, all of `range`).
    struct SpokenTime: Equatable {
        struct StandIn: Equatable {
            /// The digits read instead, lowercased as the parser's words are ("4:30", "at", "!4", "15"), with the marks
            /// that ended the words.
            var lower: String
            var covers: Range<Int>
        }
        var range: Range<Int>
        var standIns: [StandIn]
    }

    /// The times, counts, days and spans said in words in `said` (the words as typed, any case), left to right. The days
    /// and spans are read first (`spokenDays`, brief 195), and the times and counts on the words with their digits in place.
    func spokenTimes(in said: [String]) -> [SpokenTime] {
        let lowers = said.map { $0.lowercased() }
        // Capitals in a text with no lower-case letter say nothing ("CALL MOM AT FOUR").
        let allCaps = !said.contains { $0.contains(where: \.isLowercase) }
        let days = spokenDays(said, lowers, allCaps: allCaps).filter { Self.isWhole($0, words: said.count) }
        guard !days.isEmpty else {
            return timesAndCounts(said, lowers, allCaps: allCaps).filter { Self.isWhole($0, words: said.count) }
        }
        // The words with each day's digits in place, and the words as said each one stands for.
        var saidRead: [String] = [], lowersRead: [String] = [], origin: [Range<Int>] = []
        func keep(_ range: Range<Int>) { for j in range { saidRead.append(said[j]); lowersRead.append(lowers[j]); origin.append(j..<(j + 1)) } }
        var k = 0
        for day in days {
            keep(k..<day.range.lowerBound)
            for standIn in day.standIns {
                saidRead.append(said[standIn.covers].joined(separator: " "))
                lowersRead.append(standIn.lower)
                origin.append(standIn.covers)
            }
            k = day.range.upperBound
        }
        keep(k..<said.count)
        func saidRange(_ read: Range<Int>) -> Range<Int> { origin[read.lowerBound].lowerBound..<origin[read.upperBound - 1].upperBound }
        // Whole on the words read, before they are mapped back to the words as said.
        let times = timesAndCounts(saidRead, lowersRead, allCaps: allCaps).filter { Self.isWhole($0, words: lowersRead.count) }.map { time in
            SpokenTime(range: saidRange(time.range),
                       standIns: time.standIns.map { .init(lower: $0.lower, covers: saidRange($0.covers)) })
        }
        return (days.filter { day in !times.contains { $0.range.overlaps(day.range) } } + times)
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Each word read in place of words as said stands for at least one of them, in order, and together for all of the
    /// time's words, inside the `words` there are: one that does not is no reading (a rule that let one through crashed
    /// the parser on a keystroke: review round 1, T3 and T7).
    static func isWhole(_ time: SpokenTime, words: Int) -> Bool {
        var at = time.range.lowerBound
        for standIn in time.standIns {
            guard standIn.covers.lowerBound == at, !standIn.covers.isEmpty else { return false }
            at = standIn.covers.upperBound
        }
        return !time.standIns.isEmpty && at == time.range.upperBound && at <= words
    }

    /// The times and counts said in words in `said`, whose lowercased words are `lowers` (a day said in words already in
    /// digits there), left to right.
    private func timesAndCounts(_ said: [String], _ lowers: [String], allCaps: Bool) -> [SpokenTime] {
        // Most texts hold no number word: nothing to look at.
        guard lowers.contains(where: { Self.mayStartSpokenTime(Self.plain($0)) }) else { return [] }
        var found: [SpokenTime] = []
        var i = 0
        while i < said.count {
            if let time = spokenTime(said, lowers, at: i, allCaps: allCaps) ?? Self.spokenCount(lowers, at: i) {
                found.append(time)
                i = time.range.upperBound
            } else {
                i += 1
            }
        }
        return found
    }

    /// The words as typed with each time or count said in words made one word (several, where an "at" stands in), whose
    /// lowercased form is the digits (`spokenTimes`).
    func readingSpokenTimes(_ words: [Word], in input: String) -> [Word] {
        let times = spokenTimes(in: words.map(\.text))
        guard !times.isEmpty else { return words }
        var out: [Word] = []
        var k = 0
        for time in times {
            out.append(contentsOf: words[k..<time.range.lowerBound])
            for standIn in time.standIns {
                // `isWhole` lets no empty one through; were one let through, it would stand for no words as said (an empty
                // word where it starts), and the reading go wrong in words rather than crash on a keystroke.
                let range: Range<String.Index>
                if standIn.covers.isEmpty {
                    let at = standIn.covers.lowerBound < words.count ? words[standIn.covers.lowerBound].range.lowerBound : input.endIndex
                    range = at..<at
                } else {
                    range = words[standIn.covers.lowerBound].range.lowerBound..<words[standIn.covers.upperBound - 1].range.upperBound
                }
                out.append(Word(text: String(input[range]), lower: standIn.lower, range: range))
            }
            k = time.range.upperBound
        }
        out.append(contentsOf: words[k...])
        return out
    }

    /// `said` (words as typed) lowercased with each time or count said in words in digits, and for each word read, the
    /// indices of the first and last words as said that it covers: for a reminder's words read outside the parser
    /// (`ReminderPhrase(token:)`, the "!" list's phrase).
    static func readingSpokenTimes(_ said: [String]) -> (words: [String], firstSaid: [Int], lastSaid: [Int]) {
        var words: [String] = []
        var firstSaid: [Int] = []
        var lastSaid: [Int] = []
        var k = 0
        func keep(_ j: Int) { words.append(said[j].lowercased()); firstSaid.append(j); lastSaid.append(j) }
        for time in QuickAddParser().spokenTimes(in: said) {
            for j in k..<time.range.lowerBound { keep(j) }
            for standIn in time.standIns {
                words.append(standIn.lower)
                let first = min(standIn.covers.lowerBound, max(0, said.count - 1))
                firstSaid.append(first)
                lastSaid.append(max(first, standIn.covers.upperBound - 1))
            }
            k = time.range.upperBound
        }
        for j in k..<said.count { keep(j) }
        return (words, firstSaid, lastSaid)
    }

    // MARK: - One time

    private func spokenTime(_ said: [String], _ lowers: [String], at i: Int, allCaps: Bool) -> SpokenTime? {
        let first = lowers[i]
        let hasAt = first == "at" || first == "!at"
        // The words after an "at" were read with it: alone they are no time either.
        if !hasAt, i > 0, ["at", "!at"].contains(lowers[i - 1]) { return nil }
        let start = hasAt ? i + 1 : i
        // "!four pm", "!half past four": the "!" of a reminder typed in front of the words.
        let bang = !hasAt && first.hasPrefix("!") && !first.hasPrefix("!!")
        guard start < said.count, let body = Self.spokenBody(lowers, at: start, dropBang: bang) else { return nil }
        let end = body.end
        // am or pm after the words, as the parser reads them after digits ("4 pm", "4 p.m.", "4 p. m.").
        var meridiem = body.punctuated || body.oclock ? nil : DateExpressionParser.meridiem(in: lowers, at: end)
        // "at one am I right": the verb, not the morning.
        if meridiem != nil, Self.plain(lowers[end]) == "am", end + 1 < lowers.count, Self.plain(lowers[end + 1]) == "i" { meridiem = nil }
        // A bare hour and its minutes opening the text or a sentence ("Five thirty tomorrow pick up the kids"; brief 195).
        // Said as one word ("Four-thirty") they leave no word for the digits after the "at" that stands in: `isWhole`
        // refuses that reading, the one guard there is (review round 2).
        let openingMinutes = !hasAt && !bang && meridiem == nil && !body.oclock && !body.pastTo && body.minute != 0
            && !Self.isMidSentence(said, i)
        // 1. Something makes them a time.
        guard hasAt || meridiem != nil || body.oclock || body.pastTo || openingMinutes else { return nil }
        // 2. A capital in the middle of a sentence is a name.
        if !allCaps {
            for k in start..<end where Self.isMidSentence(said, k) {
                let word = said[k].hasPrefix("!") ? String(said[k].dropFirst()) : said[k]
                if word.contains(where: \.isUppercase) { return nil }
            }
        }
        // 3. Not after these words.
        let before = i > 0 ? Self.plain(lowers[i - 1]) : nil
        if !hasAt, body.oclock || meridiem != nil || body.pastTo, let before, Self.timeDeterminers.contains(before) { return nil }
        if hasAt, let before, Self.countWordsBeforeAt.contains(before) { return nil }
        if Self.isOvenTemperature(body, said, lowers, at: i) { return nil }
        // 5. The sayings.
        if !body.pastTo, body.hour == 1, body.minute == 0, !body.punctuated, meridiem == nil {
            let next = end < lowers.count ? Self.plain(lowers[end]) : nil
            if hasAt, next == "with", let before, Self.isBeing(before) { return nil }
            // "At one with nature, plan a hike": the saying, opening the text or a sentence (round 3).
            if hasAt, next == "with", !Self.isMidSentence(said, i) { return nil }
            if next == "and", end + 2 < lowers.count, Self.plain(lowers[end + 1]) == "the", Self.plain(lowers[end + 2]) == "same" {
                return nil
            }
        }
        if body.sevenEleven, meridiem == nil { return nil }
        // 4. What follows.
        let opens = !Self.isMidSentence(said, i)
        let day = dayBefore(lowers, at: i)
        let leadingDay = day.map { !Self.isMidSentence(said, $0) } ?? false
        if let meridiem {
            if !(opens || day != nil), !follows(said, lowers, at: end + meridiem.1) { return nil }
        } else if openingMinutes {
            // 4d. A minute and no am, pm or o'clock: only the end, a mark, a dash, a day or a phrase right after them, never
            // a word ("One twenty page report", "Three fifty for parking"; brief 195).
            if !followsAsAPhrase(said, lowers, at: end) { return nil }
        } else if (hasAt || body.pastTo) && (opens || leadingDay) {
            if !followsAnything(said, lowers, at: end, allCaps: allCaps, opens: opens) { return nil }
        } else if !hasAt, body.oclock, opens || leadingDay, !follows(said, lowers, at: end) {
            // 4e. O'clock with no "at" opening the text or a sentence, or after a leading day ("Four o'clock dentist
            // tomorrow"; brief 195): what follows a time said with "at" there, where a day or repeat stands in the text too,
            // and never "Five o'clock shadow".
            let next = end < lowers.count ? Self.plain(lowers[end]) : nil
            if next.map({ Self.oclockNames.contains($0) }) == true { return nil }
            guard followsAnything(said, lowers, at: end, allCaps: allCaps, opens: opens),
                  holdsADay(lowers, besides: i..<end) else { return nil }
        } else if !follows(said, lowers, at: end) {
            return nil
        }
        let digits = body.minute == 0 && !body.pastTo ? "\(body.hour)" : String(format: "%d:%02d", body.hour, body.minute)
        let marks = String(lowers[body.end - 1].reversed().prefix(while: { Self.marks.contains($0) }).reversed())
        let prefix = bang ? "!" : ""
        var standIns: [SpokenTime.StandIn]
        if hasAt || meridiem != nil {
            standIns = [.init(lower: prefix + digits + marks, covers: start..<body.end)]
        } else {
            // No "at" was said: one stands in, so the hour is the open hour "at 4" is. It takes the words before the
            // hour's ("half past" four), or the hour's word before "o'clock" or the minutes ("four" thirty).
            let split = body.pastTo ? body.hourIndex : start + 1
            standIns = [.init(lower: prefix + "at", covers: start..<split), .init(lower: digits + marks, covers: split..<body.end)]
        }
        return SpokenTime(range: start..<body.end, standIns: standIns)
    }

    /// Where a day, date or repeat the parser reads ends right before `words[i]` ("tomorrow", "on friday", "every day"):
    /// the index of its first word.
    private func dayBefore(_ lowers: [String], at i: Int) -> Int? {
        guard i > 0 else { return nil }
        // The longest that ends there: "on friday", not "friday".
        for d in max(0, i - 5)..<i {
            if let found = matchDateOrStart(lowers, at: d), d + found.consumed == i { return d }
            if let (_, n) = Self.matchRecurrence(lowers, at: d), d + n == i { return d }
        }
        return nil
    }

    /// Rule 4a: after a time that opens the text, a sentence or a leading day, anything follows but a number, a saying's
    /// noun, the narrowed joins, a count, an age or a measure (a unit, a count's word; a plural noun only where the time
    /// opens the text or a sentence), and an address (a street's word after the next word).
    private func followsAnything(_ said: [String], _ lowers: [String], at k: Int, allCaps: Bool, opens: Bool) -> Bool {
        if follows(said, lowers, at: k) { return true }
        guard k < lowers.count else { return true }
        let next = Self.plain(lowers[k])
        if Self.isNumber(next) || Self.sayingNouns.contains(next) || Self.isNarrowedJoin(lowers, at: k) { return false }
        // A count, an age or a measure: "at six months", "at two each".
        if DateExpressionParser.unitDays(next) != nil || DateExpressionParser.unitMinutes(next) != nil
            || Self.countFollowers.contains(next) { return false }
        // A plural noun, only where the time opens the text or a sentence ("At three locations, check the stock"); after a
        // leading day it is the task ("tomorrow at four drinks with Sam"). A capitalised word is a name ("At one James
        // lunch") unless the word after it has a capital too ("at four Corners Pizza").
        if opens, Self.isPlural(next) {
            func capital(_ j: Int) -> Bool { j < said.count && said[j].contains(where: \.isUppercase) }
            if allCaps || !capital(k) || capital(k + 1) { return false }
        }
        // An address: a street's word after the next word ("tomorrow at five Main Street", "tomorrow at one Oak Court").
        let after = k + 1 < lowers.count ? Self.plain(lowers[k + 1]) : nil
        if after.map({ Self.streetWords.contains($0) }) == true { return false }
        return true
    }

    /// A plural noun: a word ending in "s", not a name's "'s", nor is, was, has, does or goes.
    static func isPlural(_ word: String) -> Bool {
        guard word.count > 2, word.hasSuffix("s"), !word.hasSuffix("'s"), !word.hasSuffix("\u{2019}s") else { return false }
        return !["is", "was", "has", "does", "goes"].contains(word)
    }

    /// Rule 3: an oven's temperature said as an hour and minutes ("Bake the cookies at three fifty"): an hour from two to
    /// five with minutes of twenty-five or fifty, after a cooking verb (no thing's name: "the roast") or "oven" in the same
    /// clause, with at most three words between.
    static func isOvenTemperature(_ body: SpokenBody, _ said: [String], _ lowers: [String], at i: Int) -> Bool {
        guard !body.pastTo, (2...5).contains(body.hour), [25, 50].contains(body.minute) else { return false }
        for v in stride(from: i - 1, through: max(0, i - 4), by: -1) {
            if ReminderPhrase.endsClause(said[v]) { return false }
            let word = plain(lowers[v])
            // "the oven" is the oven; "the roast" is a thing, not the verb.
            if word == "oven" { return true }
            guard cookingVerbs.contains(word) else { continue }
            return v == 0 || !timeDeterminers.contains(plain(lowers[v - 1]))
        }
        return false
    }

    /// Rule 4c: what stands at `words[k]` lets the words before it be a time.
    private func follows(_ said: [String], _ lowers: [String], at k: Int) -> Bool {
        guard k < lowers.count else { return true }
        if ReminderPhrase.endsClause(said[k - 1]) || ["-", "–", "—"].contains(said[k]) { return true }
        // A phrase switched off where it stands (the card's tap): it is still a phrase the parser read.
        if said[k].unicodeScalars.contains(where: { (0xF0000...0xFFFFD).contains($0.value) }) { return true }
        // A symbol or an emoji, or a word in brackets.
        if !said[k].contains(where: { $0.isLetter || $0.isNumber }) || said[k].hasPrefix("(") { return true }
        let next = Self.plain(lowers[k])
        let after = k + 1 < lowers.count ? Self.plain(lowers[k + 1]) : nil
        if Self.isNarrowedJoin(lowers, at: k) { return false }
        if Self.joiningWords.contains(next) {
            // "at nine to five", "at two to three": a span, or "ten to five" said the other way.
            if next == "to", let after, Self.hourWords[after] != nil || Int(after) != nil { return false }
            return true
        }
        // "at four sharp" where something that may follow, or the end, comes after it; "at four or so"; "at four if …".
        if next == "sharp" { return follows(said, lowers, at: k + 1) }
        if next == "if" || (next == "or" && after == "so") { return true }
        // A part of the day: "in the afternoon", "this morning".
        let parts: Set<String> = ["morning", "afternoon", "evening", "night"]
        if next == "in", after == "the", k + 2 < lowers.count, parts.contains(Self.plain(lowers[k + 2])) { return true }
        if next == "this", let after, parts.contains(after) { return true }
        // A day or date, or another phrase the parser reads (a count said in words in it read as its digits).
        if matchDateOrStart(lowers, at: k) != nil { return true }
        let ahead = Self.countsInDigits(Array(lowers[k..<min(lowers.count, k + 8)]))
        if startsPhrase(ahead, at: 0) { return true }
        return Self.spokenPriority(lowers, at: k) != nil
    }

    /// Rule 4d: right after a bare hour and its minutes opening a sentence, a day or date, or another phrase the parser
    /// reads; no joining word (brief 195). Never the end of the text, a mark ending their last word or a dash, with a day
    /// elsewhere or not (review round 2: "Four fifty, stamps tomorrow" is a price, "Seven forty seven, flight tomorrow" a
    /// flight, "Nine eleven, memorial on Friday" a date said as numbers).
    private func followsAsAPhrase(_ said: [String], _ lowers: [String], at k: Int) -> Bool {
        guard k < lowers.count else { return false }
        if ReminderPhrase.endsClause(said[k - 1]) || ["-", "–", "—"].contains(said[k]) { return false }
        if matchDateOrStart(lowers, at: k) != nil { return true }
        if startsPhrase(Self.countsInDigits(Array(lowers[k..<min(lowers.count, k + 8)])), at: 0) { return true }
        return Self.spokenPriority(lowers, at: k) != nil
    }

    /// Rule 4e: a day, date or repeat the parser reads stands somewhere in `lowers` outside `time`.
    private func holdsADay(_ lowers: [String], besides time: Range<Int>) -> Bool {
        lowers.indices.contains { j in
            guard !time.contains(j) else { return false }
            if let found = matchDateOrStart(lowers, at: j), !time.overlaps(j..<(j + found.consumed)) { return true }
            if let (_, n) = Self.matchRecurrence(lowers, at: j), !time.overlaps(j..<(j + n)) { return true }
            return false
        }
    }

    /// "and" before a number, "a half", "under", "up" or "over" ("at twelve and under", "at two and a half"); "at" before
    /// "once" or "a time" ("look at three at a time"): a count's, not a joining word.
    static func isNarrowedJoin(_ lowers: [String], at k: Int) -> Bool {
        func word(_ j: Int) -> String? { j < lowers.count ? plain(lowers[j]) : nil }
        switch word(k) {
        case "and":
            guard let after = word(k + 1) else { return false }
            return isNumber(after) || ["under", "up", "over"].contains(after) || (after == "a" && word(k + 2) == "half")
        case "at":
            return word(k + 1) == "once" || (word(k + 1) == "a" && word(k + 2) == "time")
        default:
            return false
        }
    }

    // MARK: - A count before its unit

    /// A count said in words right before its unit, where its digits are read (`spokenTimes`): after "every" before days,
    /// weeks, months or years ("every two weeks"); after "in" before any unit ("in fifteen minutes", "in sixty days"); and
    /// before a unit and "before" ("remind me thirty minutes before", "!thirty minutes before").
    static func spokenCount(_ lowers: [String], at c: Int) -> SpokenTime? {
        var first = lowers[c]
        let bang = first.hasPrefix("!") && !first.hasPrefix("!!")
        if bang { first.removeFirst() }
        guard let (count, length) = spokenCountWords(lowers, at: c, first: first), c + length < lowers.count,
              lowers[c..<(c + length)].allSatisfy({ plain($0) == $0 }) else { return nil }
        let unit = DateExpressionParser.normalize(lowers[c + length])
        var previous = c > 0 ? plain(lowers[c - 1]) : ""
        if previous.hasPrefix("!") { previous.removeFirst() }
        let next = c + length + 1 < lowers.count ? DateExpressionParser.normalize(lowers[c + length + 1]) : nil
        let reads: Bool
        if !bang, previous == "every" {
            reads = DateExpressionParser.unitDays(unit) != nil
        } else if !bang, previous == "in" {
            reads = DateExpressionParser.unitDays(unit) != nil || DateExpressionParser.unitMinutes(unit) != nil
        } else {
            reads = ReminderPhrase.unitMinutes(unit) != nil && next == "before"
        }
        guard reads else { return nil }
        return SpokenTime(range: c..<(c + length), standIns: [.init(lower: (bang ? "!" : "") + "\(count)", covers: c..<(c + length))])
    }

    /// The count said in words at `lowers[c]` (`first`, its "!" dropped) and how many words it takes: one to twelve,
    /// fifteen, twenty, thirty, forty-five or "forty five", sixty, ninety.
    static func spokenCountWords(_ lowers: [String], at c: Int, first: String) -> (Int, Int)? {
        if first == "forty", c + 1 < lowers.count, lowers[c + 1] == "five" { return (45, 2) }
        if let n = hourWords[first] ?? countWords[first] { return (n, 1) }
        return nil
    }

    /// `lowers` with each count said in words before its unit in digits (`spokenCount`): what another phrase reads.
    static func countsInDigits(_ lowers: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < lowers.count {
            if let count = spokenCount(lowers, at: i) {
                out += count.standIns.map(\.lower)
                i = count.range.upperBound
            } else {
                out.append(lowers[i])
                i += 1
            }
        }
        return out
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
        /// "seven eleven", "seven-eleven": the shop, said as a time.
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
        // "four-thirty", "four-forty-five", "four-oh-five"; "seven-eleven" is the shop
        if parts.count > 1 {
            guard let minute = minute(Array(parts.dropFirst())) else { return nil }
            return SpokenBody(hour: hour, minute: minute, end: s + 1, hourIndex: s, punctuated: punctuated(s),
                              sevenEleven: hour == 7 && parts.dropFirst().elementsEqual(["eleven"]))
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
        } else if word(s + 1) == "o", !punctuated(s + 1), word(s + 2) == "clock" {
            // "five o clock", as dictation sometimes spaces it
            body.oclock = true; body.end = s + 3; body.punctuated = punctuated(s + 2)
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

    /// A word that may open a time or a count said in words.
    static func mayStartSpokenTime(_ word: String) -> Bool {
        let w = word.hasPrefix("!") ? String(word.dropFirst()) : word
        let head = String(w.split(separator: "-").first ?? "")
        return hourWords[head] != nil || countWords[head] != nil || head == "forty" || w == "half" || w == "quarter"
    }

    /// A number in words or digits: what never follows a time said before the task ("Tomorrow at two three bedroom…").
    static func isNumber(_ word: String) -> Bool {
        guard let first = word.first else { return false }
        if first.isNumber { return true }
        let head = String(word.split(separator: "-").first ?? "")
        return hourWords[head] != nil || teenWords[head] != nil || tensWords[head] != nil || countWords[head] != nil
            || ["sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "dozen"].contains(head)
    }

    /// Before "at one with": "be at one with it", "I'm at one with this".
    static func isBeing(_ word: String) -> Bool {
        if beingWords.contains(word) { return true }
        return ["'s", "'m", "'re", "\u{2019}s", "\u{2019}m", "\u{2019}re"].contains { word.hasSuffix($0) }
    }

    static let marks: Set<Character> = [",", ".", ";", ":", "!", "?"]
    static let hourWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                            "ten": 10, "eleven": 11, "twelve": 12]
    static let oneWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
    static let teenWords = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                            "seventeen": 17, "eighteen": 18, "nineteen": 19]
    static let tensWords = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50]
    /// The counts past twelve read before a unit (`spokenCount`).
    static let countWords = ["fifteen": 15, "twenty": 20, "thirty": 30, "forty-five": 45, "sixty": 60, "ninety": 90]
    /// Rule 4c's joining words: after them the sentence goes on with the task ("at four with Sam", "at four to plan").
    static let joiningWords: Set<String> = ["with", "for", "to", "and", "about", "then", "at", "before", "please"]
    /// Rule 5: before "at one with": "be at one with it", "feel at one with the world".
    static let beingWords: Set<String> = ["be", "is", "am", "are", "was", "were", "been", "being", "feel", "feels", "felt",
                                          "feeling", "become", "becomes", "became", "becoming"]
    /// Rule 3: o'clock, am or pm with no "at" after these is a thing's name ("my four o'clock", "the one PM candidate").
    static let timeDeterminers: Set<String> = ["the", "a", "an", "my", "your", "his", "her", "our", "their", "this", "that", "next",
                                           "each", "every"]
    /// Rule 3: the cooking verbs before an oven's temperature (`isOvenTemperature`).
    static let cookingVerbs: Set<String> = ["bake", "baked", "roast", "roasted", "broil", "broiled", "preheat", "preheated"]
    /// Rule 3: before "at", the number is a count, a score or a price ("look at two", "tied at two").
    static let countWordsBeforeAt: Set<String> = ["look", "looking", "looked", "tied", "leading", "trailing", "sell", "sold",
                                                  "priced", "capped"]
    /// Rule 4a: a saying's noun after the hour ("At one point", "Tomorrow at one time"), or a name's word (the brief's Four
    /// Seasons, Five Guys, Six Flags, after a leading day too). Other words ending in "s" ("points", "plus") are held by
    /// `isPlural` where the time opens the text; "hundred" and "thousand" by `isNumber`.
    static let sayingNouns: Set<String> = ["point", "time", "go", "once", "first", "stage", "of", "or", "a", "an", "the", "end",
                                           "glance", "sitting", "percent", "remove", "step", "am", "seasons", "guys", "flags"]
    /// Rule 4a: after a leading time these make the number a count, an age or a measure (round 3); their plurals are held
    /// by `isPlural`.
    static let countFollowers: Set<String> = ["old", "each", "per", "dollar", "pound", "mile", "people", "side", "level"]
    /// Rule 4e: after o'clock opening a sentence, a thing's name, not a time ("Five o'clock shadow", "four o'clock flowers").
    static let oclockNames: Set<String> = ["shadow", "shadows", "flower", "flowers", "news", "somewhere"]
    /// Rule 4a: a street's words: one word after a leading time's next word, the number is an address ("Main Street").
    static let streetWords: Set<String> = ["street", "st", "road", "rd", "lane", "ln", "avenue", "ave", "drive", "way", "boulevard",
                                           "blvd", "court", "place"]
}
