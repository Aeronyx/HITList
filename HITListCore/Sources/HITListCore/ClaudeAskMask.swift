import Foundation

/// A task's words as "Ask HITList" may say them (brief 216): plain, on their lines, and without anything Claude Duet
/// would take for a link, a code, a key or a password, since it hides the whole result for one of those. A masked word
/// costs a word of one title; a missed one costs the day's list. So the rule leans to masking:
///
/// 1. **A link or an address** is "(link)": anything with "://" or "mailto:", an e-mail address, an IP address, and a
///    bare name with a domain's ending ("example.com/a", "notes.md" too).
/// 2. **A number of four digits or more** is "(number)", its groups counted together ("555-0134", "978-0-14-…"), and so
///    is a word that mixes letters and digits the way an order, a booking or a flight does ("UA1182", "X7K9QT"). What a
///    person reads as something else stays: a year, a time, "10,000", "0.9.24", "iPhone 16", "WWDC26". Five digits in
///    groups are a number too; four in small groups are not ("pages 10-25").
///    A key or a recovery code in groups is one too, letters or not ("GARZ-H7GW-9JPT", "c8n4-3ujj").
/// 3. **What is said to be a secret** is "(hidden)": all that follows "password is", "PIN:", "login =" on its line, the
///    word after "password", "PIN", "code", "token" and the like when it has a digit or is all capitals, every line under
///    "Recovery codes:", and anything in the shape of a key. "Change the bank password" says none and stays, and so does
///    "Login: fix the button".
///
/// And some words are only written another way, because as they stand they have the shape of a code: "2026-12-26" is
/// "26 Dec 2026", "$1250" is "$1,250", "250g" is "250 g", "10:30-11:45" is "10:30 to 11:45", and "CALL MOM NOW", three
/// groups of capitals, is "Call Mom Now".
/// That comes after every key and code has been looked for in the words as they were typed: respelled, no piece of one
/// looks like it any more. So a title may come back from Claude a little changed; no title is matched by that form, it is
/// only offered (`ClaudeAskMeaning`).
///
/// Masked before it is cut to length, so half a number never shows. Not a guard of the @private rule: a hidden task
/// never gets this far (`ClaudeToolHandler`).
public enum ClaudeAskMask {
    public static let link = "(link)"
    public static let number = "(number)"
    public static let hidden = "(hidden)"

    /// Characters read of one text: several times what a reply can hold. A description may be a hundred times as long.
    public static let longest = 6_000

    /// `text` as a reply may hold it: one line, or its own lines with `lines`; at most `limit` UTF-16 units, cut at a word.
    public static func plain(_ text: String, atMost limit: Int? = nil, lines: Bool = false) -> String {
        var out = visible(text.count > longest ? beginning(of: text) : text, lines: lines)
        out = links(in: out)
        out = keys(in: out)
        // Under its heading first, then in groups, then by the word before it.
        out = lists(in: out)
        out = codes(in: out)
        out = secrets(in: out)
        out = reworded(out)
        out = numbers(in: out)
        out = references(in: out)
        out = Pattern.spelledDigits.replace(in: out, with: number)
        out = Pattern.unitAtNumber.replace(in: out, with: "$1 $2")
        // "$1,250.50" as on a cheque, and a million by its thousands: six digits in a row are a code.
        out = Pattern.cents.replace(in: out, with: "$1 and $2/100")
        out = Pattern.millions.replace(in: out) { $0[1] + " thousand" + ($0[2] == "000" ? "" : " and " + String(Int($0[2]) ?? 0)) }
        // "LR44 batteries" has the shape of an account's number: two letters, two digits, letters by the four.
        out = Pattern.accountShape.replace(in: out, with: "$1/$2")
        out = spaced(groups(in: out))
        return limit.map { cut(out, to: $0) } ?? out
    }

    /// Whether six digits or more follow each other with no more than two marks between any of them, which is how a code is
    /// written out: "4 8 2-9 1 3", and "(Sat Jan 12)" with "10. 24 eggs" under it.
    static func hasLooseDigits(_ text: String) -> Bool { Pattern.looseDigits.isIn(text) }

    /// `text` with no such digits in it. Numbers side by side are put further apart, first where there is a space or a line's
    /// end between them ("12/26 10:30" → "12/26 · 10:30"), then at any mark but a time's or an amount's own. What is still
    /// one after that is a number.
    static func spaced(_ text: String) -> String {
        Pattern.looseDigits.replace(in: text) { match in
            var out = match[0]
            for gap in [Pattern.spaceBetweenNumbers, Pattern.markBetweenNumbers] where hasLooseDigits(out) {
                out = gap.replace(in: out) { widened($0[0]) }
            }
            return hasLooseDigits(out) ? number : out
        }
    }

    /// One mark or two, between two numbers, as three or more.
    private static func widened(_ gap: String) -> String {
        if gap.contains("\n") { return gap.replacingOccurrences(of: "\n", with: "\n– ") }
        if gap == ", " || gap == "; " { return " & " }
        guard gap.contains(where: \.isWhitespace) else {
            return gap.count == 1 ? " \(gap) " : "\(gap.prefix(1)) \(gap.dropFirst()) "
        }
        let mark = gap.trimmingCharacters(in: .whitespaces)
        return gap.first?.isWhitespace == true ? " · \(mark)" : "\(mark) · "
    }

    // MARK: - What must not meet

    /// Whether an answer says "code", "PIN" or the like and has letters and digits together anywhere else in it. Duet takes
    /// the two for a code and hides all of it: the day with a code review and a sixtieth birthday.
    static func hasAMeeting(_ answer: String) -> Bool { Pattern.codeWord.isIn(answer) && Pattern.mix.isIn(answer) }

    /// `answer` with its letters and digits a mark apart, when one of those words is in it: "60’th", "LR/44", "5W/30". Never a
    /// space or a hyphen, which would leave short groups in a row, another shape of a code.
    public static func parted(_ answer: String) -> String { hasAMeeting(answer) ? partedAlways(answer) : answer }

    static func partedAlways(_ text: String) -> String { Pattern.mix.replace(in: text) { apart($0[0]) } }

    /// One run of letters and digits in pieces that are nothing but the one or the other, or shorter than a code is.
    private static func apart(_ word: String) -> String {
        if let ending = word.wholeMatch(of: #/(\d+|[A-Za-z]+\d+)(st|nd|rd|th|s)/#) { return ending.1 + "’" + ending.2 }
        // "5W30" as it is on the can.
        if let oil = word.wholeMatch(of: #/(\d{1,2}[A-Za-z])(\d{1,2})/#) { return oil.1 + "/" + oil.2 }
        var out = ""
        for character in word {
            if let last = out.last, isDigit(last) != isDigit(character) { out.append("/") }
            out.append(character)
        }
        return out
    }

    /// Whether `text` holds one of the masks, as Claude hands back a title it was given: written into a task it would
    /// take the place of what it stands for.
    public static func holdsAMask(_ text: String) -> Bool {
        [link, number, hidden].contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// `text` without the masks in it: what is left to look for.
    static func withoutMasks(_ text: String) -> String {
        [link, number, hidden].reduce(text) { $0.replacingOccurrences(of: $1, with: " ", options: .caseInsensitive) }
    }

    /// `text` in at most `limit` UTF-16 units, cut at a space where one is near, with "…".
    public static func cut(_ text: String, to limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var out = "", used = 1
        for character in text {
            used += character.utf16.count
            guard used <= limit else { break }
            out.append(character)
        }
        if let space = out.lastIndex(where: \.isWhitespace), out[..<space].utf16.count > limit / 2 { out = String(out[..<space]) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// The first `longest` characters, up to a line's end or a space, so nothing is left of a number cut through.
    private static func beginning(of text: String) -> String {
        let start = text.prefix(longest)
        let end = start.lastIndex(where: \.isNewline) ?? start.lastIndex(where: \.isWhitespace) ?? start.startIndex
        return String(start[..<end])
    }

    // MARK: - Characters

    /// No character that draws nothing or turns the text around, one space at a time, no empty line. The joiner inside
    /// an emoji stays; between letters or digits it would hide a number from the rules below.
    static func visible(_ text: String, lines: Bool) -> String {
        let scalars = Array(ClaudeAskReader.cleaned(text).unicodeScalars)
        var out = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if scalar == "\u{200D}" {
                let near = [index > 0 ? scalars[index - 1] : nil, index + 1 < scalars.count ? scalars[index + 1] : nil]
                if near.contains(where: { $0.map { $0.properties.isAlphabetic || $0.properties.numericType != nil } ?? true }) { continue }
            }
            out.append(scalar)
        }
        let kept = String(out).split(whereSeparator: \.isNewline).map { ClaudeAskReader.oneLine(String($0)) }.filter { !$0.isEmpty }
        return kept.joined(separator: lines ? "\n" : " ")
    }

    // MARK: - Links

    static func links(in text: String) -> String {
        var out = Pattern.markdownLink.replace(in: text, with: "$1 " + link)
        out = Pattern.schemeLink.replace(in: out) { link + endMarks(of: $0[0]) }
        out = Pattern.mailAddress.replace(in: out, with: link)
        out = Pattern.ipAddress.replace(in: out, with: link)
        return Pattern.bareDomain.replace(in: out) { match in
            let name = match[0].prefix { !"/:?#".contains($0) }
            guard let ending = name.split(separator: ".").last, domainEndings.contains(ending.lowercased()) else { return match[0] }
            return link + endMarks(of: match[0])
        }
    }

    /// The marks a sentence puts after a link, which are not its own.
    private static func endMarks(of match: String) -> String {
        String(match.reversed().prefix { ".,;:!?)]}'\"”’".contains($0) }.reversed())
    }

    /// Endings a bare "name.ending" is a link for: every country's, and the common others.
    static let domainEndings: Set<String> = {
        let countries = Locale.Region.isoRegions.map { $0.identifier.lowercased() }.filter { $0.count == 2 }
        return Set(countries).union([
            "uk", "eu", "su", "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "app", "dev", "page",
            "site", "online", "store", "shop", "tech", "cloud", "blog", "news", "live", "link", "email", "xyz", "club", "design",
            "studio", "agency", "world", "today", "zone", "life", "space", "website", "wiki", "art", "bank", "health", "care",
            "events", "tickets", "travel", "family", "local", "localhost", "onion", "arpa",
        ])
    }()

    // MARK: - Secrets

    static func keys(in text: String) -> String { Pattern.keyShape.replace(in: text, with: hidden) }

    static func secrets(in text: String) -> String {
        var out = Pattern.secretAfterMark.replace(in: text, with: "$1 " + hidden)
        out = Pattern.codeAfterMark.replace(in: out) { match in
            guard isPlainWords(match[2]) || isAboutAThing(match[1], match[2]) else { return match[1] + " " + hidden }
            // "Code: refactor the parser": a long word right after the mark is what a secret looks like, so the mark goes.
            let words = match[2].split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else { return match[0] }
            return words[0].count < 8 && !match[1].lowercased().hasPrefix("cred") ? match[0] : match[1] + " – " + words.joined(separator: " ")
        }
        // "Wifi password - Tortuga88", and a dash as people put one anywhere: "Bus pass - renew online".
        out = Pattern.secretAfterDash.replace(in: out) { isPlainWords($0[2]) ? $0[0] : $0[1] + " " + hidden }
        out = Pattern.codeAfterDash.replace(in: out) { match in
            let isOne = match[2].split(whereSeparator: \.isWhitespace).contains(where: mayBeASecret) || looksLikeAKey(match[2])
            return isOne ? match[1] + " " + hidden : match[0]
        }
        out = Pattern.secretAfterIs.replace(in: out, with: "$1 " + hidden)
        out = Pattern.codeAfterIs.replace(in: out, with: "$1 " + hidden)
        out = Pattern.secretThenValue.replace(in: out, with: "$1 " + hidden)
        out = Pattern.codeThenValue.replace(in: out, with: "$1 " + hidden)
        // A key in groups that `codes` found right after its word.
        return Pattern.secretThenNumber.replace(in: out, with: "$1 " + hidden)
    }

    /// Whether what follows `word` and its mark is about a thing: "Keys: wallet, passport", "Key: under mat", "Keys: 2 copies".
    /// Three digits, letters with a digit among them or, after one key, one word alone may be the key itself; and so may any
    /// digit of a lock's combination. Never after "pass", which is how most people write a password down.
    private static func isAboutAThing(_ word: String, _ said: String) -> Bool {
        let words = said.split(whereSeparator: \.isWhitespace), digits = said.filter(isDigit).count
        guard !words.isEmpty else { return true }
        guard Pattern.thing.isIn(word), digits < (word.lowercased().hasPrefix("comb") ? 1 : 3), !words.contains(where: mayBeASecret),
              !looksLikeAKey(words.joined(separator: " ")) else { return false }
        return words.count > 1 || word.lowercased().hasSuffix("s")
    }

    /// Whether a word is a password by its looks, where one is expected: letters with a digit among them ("hunter2", not "10am"
    /// or "2nd"), or three digits and more, a year's too ("Gate 1942").
    private static func mayBeASecret(_ word: Substring) -> Bool {
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        guard let first = bare.first, hasDigit(bare) else { return false }
        guard bare.contains(where: \.isLetter) else { return bare.count >= 3 && bare.allSatisfy(isDigit) }
        return !(isDigit(first) && isOrdinary(bare))
    }

    /// What the lines under one are.
    private enum Under {
        case nothing
        /// "Recovery codes:", "Passwords": secrets, but for a line that is a sentence. After one it is `maybe`.
        case secrets
        /// "Backup codes" with no mark, or a word for something else as well ("keys" on a packing list): only a line that
        /// looks like one; a single word or a line with a password in it only where the heading leaves less doubt.
        case maybe(aWordToo: Bool, aPasswordToo: Bool)
        /// "Seed phrase": all that follows, for its lines are words.
        case phrase
    }

    /// Lines under a heading that names several secrets.
    private static func lists(in text: String) -> String {
        guard text.contains("\n") else { return text }
        var out: [String] = [], under = Under.nothing
        for line in text.split(separator: "\n").map(String.init) {
            let isOne = switch under {
            case .nothing: false
            // "Home wifi sunflower" is a name and a password; a sentence has more to say.
            case .secrets: !isPlainWords(line) || line.split(separator: " ").count < 4
            case .maybe(let aWordToo, let aPasswordToo):
                looksLikeAKey(line) || (aWordToo && !line.contains(" ")) || (aPasswordToo && line.split(separator: " ").contains(where: mayBeASecret))
            case .phrase: true
            }
            if isOne {
                if out.last != hidden { out.append(hidden) }
                continue
            }
            if Pattern.phraseHeading.isIn(line) { under = .phrase
            } else if Pattern.thingsHeading.isIn(line) {
                under = .maybe(aWordToo: false, aPasswordToo: Pattern.markAtTheEnd.isIn(line) || Pattern.secretsHeading.isIn(line))
            } else if Pattern.listHeading.isIn(line) {
                let isSure = Pattern.markAtTheEnd.isIn(line) || Pattern.passwordsHeading.isIn(line)
                under = isSure ? .secrets : .maybe(aWordToo: true, aPasswordToo: true)
            } else if case .secrets = under { under = .maybe(aWordToo: true, aPasswordToo: true)
            } else { under = .nothing }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    /// Whether there is a key or a code in it by its own looks: one in groups, a long number, letters and digits by turns.
    private static func looksLikeAKey(_ text: String) -> Bool {
        let groups = codes(in: keys(in: text))
        return groups != text || numbers(in: groups) != groups || Pattern.capitals.isIn(text)
    }

    /// Three words or more that are nothing but words: a sentence, not a secret.
    static func isPlainWords(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()\"“”'‘’")) }.filter { !$0.isEmpty }
        return words.count >= 3 && words.allSatisfy { word in
            word.first!.isLetter && word.dropFirst().allSatisfy { $0.isLowercase || "'’-".contains($0) }
        }
    }

    // MARK: - Codes in groups

    /// Keys and codes in groups, as they were typed.
    static func codes(in text: String) -> String {
        let out = Pattern.joinedGroups.replace(in: text) { match in
            isACode(match[0].split { "-–_".contains($0) }.map(String.init)) ? number : match[0]
        }
        // With no digit in it, "CALL JOHN BACK" is three words and "YLHO RGBP CAWT" is not.
        let capitals = Pattern.spacedCapitals.replace(in: out) { match in
            runs(in: match[0]) { run in run.contains { hasDigit($0) ? !isAYear($0) : !Pattern.sayable.isIn($0) } }
        }
        // Right after "password" two groups are enough, and three need no digit.
        let named = Pattern.secretThenGroups.replace(in: capitals) { match in
            match[1] + " " + runs(in: match[2], atLeast: 2) { $0.count > 2 || $0.contains(where: hasDigit) }
        }
        return Pattern.spacedSmallLetters.replace(in: named) { runs(in: $0[0], isAKeyInSmallLetters) }
    }

    /// Words of four to six letters that stand between others of their length, and are no part of a key.
    private static let commonWords: Set<String> = [
        "code", "codes", "wifi", "pass", "keys", "pins", "with", "from", "this", "that", "they", "them", "your", "home", "work", "call", "send",
        "take", "make", "book", "read", "need", "have", "when", "then", "than", "into", "over", "until", "about", "after", "before", "back",
        "next", "week", "last", "card", "door", "gate", "safe", "bank", "mail", "file", "data", "test", "page", "list", "note", "also", "only",
        "some", "more", "most", "each", "both", "used", "uses", "must", "will", "were", "been", "here", "there", "where", "which", "their",
        "router", "again", "today", "phone", "email", "login", "given", "works", "ring", "spare", "lost", "find", "show", "open", "lock",
    ]

    /// `text`, groups with a space between them, with several of one length after each other as a number when `isAKey` says
    /// so: "ORDER Q2W5 UYQZ FUHD UV7G". A word that everybody uses is no part of one.
    private static func runs(in text: String, atLeast least: Int = 3, _ isAKey: ([String]) -> Bool) -> String {
        var words: [String] = [], run: [String] = []
        func close() {
            words += run.count >= least && isAKey(run) ? [number] : run
            run = []
        }
        for word in text.split(separator: " ").map(String.init) {
            if commonWords.contains(word.lowercased()) { close(); words.append(word); continue }
            if let last = run.last, last.count != word.count { close() }
            run.append(word)
        }
        close()
        return words.joined(separator: " ")
    }

    /// "7m22 3uuf xpwm tcpg", as a router prints its key. Three words of one length are common in small letters, so one of
    /// them must have a digit where no word has it, or two be nothing anyone says.
    private static func isAKeyInSmallLetters(_ run: [String]) -> Bool {
        let mixed = run.filter { hasDigit($0) && $0.contains(where: \.isLetter) && !Pattern.knownMix.isIn($0) }
        let odd = mixed.filter { !isOrdinary($0) }, named = mixed.filter { isOrdinary($0) && !($0.first.map(isDigit) ?? true) }
        let unsayable = run.filter { !hasDigit($0) && !Pattern.sayable.isIn($0.uppercased()) }
        return !odd.isEmpty || named.count > 1 || (!named.isEmpty && !unsayable.isEmpty) || unsayable.count > 1
    }

    /// Whether pieces held together by "-" or "_" are a key or a code: letters and digits by turns, or groups of one length
    /// with a digit in them or all in capitals. In doubt they are.
    private static func isACode(_ pieces: [String]) -> Bool {
        guard pieces.allSatisfy({ $0.count >= 3 }), !isASpan(pieces) else { return false }
        let mixed = pieces.filter { hasDigit($0) && $0.contains(where: \.isLetter) }
        let odd = mixed.filter { !isOrdinary($0) }
        let isOneLength = Set(pieces.map(\.count)).count == 1 && pieces[0].count >= 4
        guard pieces.count > 2 else {
            // "10am-12pm", "10mm-bolt" and "2027-plan" are none; "28kw-jao6" and "wux9-obnr" are.
            let quantities = pieces.filter { isAYear($0) || $0.first.map(isDigit) == true && isOrdinary($0) }
            if mixed.count == 2 { return quantities.count < 2 }
            return (odd.count == 1 && pieces.allSatisfy(hasDigit)) || (isOneLength && !mixed.isEmpty && quantities.isEmpty)
        }
        let isInCapitals = pieces.allSatisfy { $0.allSatisfy { $0.isUppercase || isDigit($0) } }
        return !odd.isEmpty || (isOneLength && (isInCapitals || !mixed.isEmpty))
    }

    /// "ch12-ch14", "a11-a15": from one to the other.
    private static func isASpan(_ pieces: [String]) -> Bool {
        let names = Set(pieces.map { $0.prefix { $0.isLetter }.lowercased() })
        return names.count == 1 && names != [""] && pieces.allSatisfy { $0.drop { $0.isLetter }.allSatisfy(isDigit) && $0.filter(isDigit).count <= 3 }
    }

    private static func hasDigit(_ text: String) -> Bool { text.contains(where: isDigit) }

    /// Letters and digits that mean something together: "10am", "500ml", "3rd", "8feb", "day3", "iPhone16".
    private static func isOrdinary(_ piece: String) -> Bool { Pattern.ordinaryPiece.isIn(piece) }

    /// An order, a booking or an account by its name, too short for `numbers` ("order 113", "booking ref QWERTY").
    static func references(in text: String) -> String {
        let out = Pattern.referenceThenLetters.replace(in: text, with: "$1 " + number)
        return Pattern.referenceThenValue.replace(in: out, with: "$1 " + number)
    }

    // MARK: - Numbers that are something else

    /// Dates in words, thousands with their comma. (A unit is set apart from its number only once every number has been
    /// looked at: "12 500ml" is not "12 500".)
    static func reworded(_ text: String) -> String {
        var out = Pattern.isoDate.replace(in: text) { date($0[1], $0[2], $0[3]) ?? $0[0] }
        // "12/26/2026" is the month first, as quick add reads it, and "26.12.2026" the day first; the other way round when
        // only that is a date.
        out = Pattern.numericDate.replace(in: out) { match in
            let year = match[4].count == 2 ? "20" + match[4] : match[4]
            let (first, second) = match[2] == "/" ? (match[1], match[3]) : (match[3], match[1])
            return date(year, first, second) ?? date(year, second, first) ?? match[0]
        }
        out = Pattern.spokenDate.replace(in: out, with: "$2 $1 $3")
        out = Pattern.yearSpan.replace(in: out) { match in
            // "2026-12" is a month, "2026-27" the year after.
            if match[2].count == 2, Int(match[2]) != ((Int(match[1]) ?? 0) + 1) % 100 { return month(match[2]).map { $0 + " " + match[1] } ?? match[0] }
            return match[1] + " to " + match[2]
        }
        out = Pattern.amount.replace(in: out) { $0[1] + thousands($0[2]) + $0[3].replacingOccurrences(of: ",", with: ".") }
        out = Pattern.amountBeforeSign.replace(in: out) { thousands($0[1]) + $0[2].replacingOccurrences(of: ",", with: ".") }
        out = Pattern.count.replace(in: out) { thousands($0[1]) + " " + $0[2] }
        // Two numbers with only a mark between them are six digits in a row.
        out = Pattern.timeSpan.replace(in: out, with: "$1 to $2")
        // "Buy 12 1000ml bottles" is twelve of them; "Omega 3 1000mg" is one capsule of it.
        out = Pattern.countOfThousands.replace(in: out) { match in
            let isACount = ["", "buy", "get", "order", "bring", "need", "pack", "take", "want", "send"].contains(match[1].trimmingCharacters(in: .whitespaces).lowercased())
            return match[1] + match[2] + (isACount ? " × " : " – ") + match[3]
        }
        return Pattern.size.replace(in: out) { match in
            guard match[0].count > 3 else { return match[0] }
            return match[1...3].filter { !$0.isEmpty }.joined(separator: " x ") + (match[4].isEmpty ? "" : " " + match[4])
        }
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static func month(_ digits: String) -> String? {
        Int(digits).flatMap { months.indices.contains($0 - 1) ? months[$0 - 1] : nil }
    }

    private static func date(_ year: String, _ month: String, _ day: String) -> String? {
        guard let name = self.month(month), let day = Int(day), (1...31).contains(day) else { return nil }
        return "\(day) \(name) \(year)"
    }

    /// "12500" → "12,500".
    static func thousands(_ digits: String) -> String {
        var out = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { out.append(",") }
            out.append(digit)
        }
        return out
    }

    /// Three short groups in a row, each with a digit or all in capitals, are what a recovery code looks like. Capitals
    /// become words ("Call Mom Now"); what is still three groups of digits is a number.
    static func groups(in text: String) -> String {
        Pattern.shortGroups.replace(in: text) { match in
            var withDigits = 0
            let words = Pattern.shortGroup.replace(in: match[0]) { group in
                guard !group[0].contains(where: \.isNumber) else { withDigits += 1; return group[0] }
                return ["AM", "PM"].contains(group[0]) ? group[0].lowercased() : group[0].prefix(1) + group[0].dropFirst().lowercased()
            }
            return withDigits >= 3 ? number : words
        }
    }

    // MARK: - Numbers

    /// One run of letters and digits.
    private struct Atom {
        var range: Range<Int>
        var digits: Int
        var isDigits: Bool { digits == range.count }
    }

    /// Line by line: "Budget 2027" and the "2." under it are two numbers. Lines of nothing but digits are one number
    /// broken over them.
    static func numbers(in text: String) -> String {
        guard text.contains("\n") else { return numbers(inLine: text) }
        var out: [String] = [], digits: [String] = []
        func close() {
            let isOne = digits.count > 1 && digits.joined().filter(isDigit).count >= 5
            out += isOne ? [number] : digits.map(numbers(inLine:))
            digits = []
        }
        for line in text.split(separator: "\n").map(String.init) {
            if hasDigit(line), !line.contains(where: \.isLetter) { digits.append(line); continue }
            close()
            out.append(numbers(inLine: line))
        }
        close()
        return out.joined(separator: "\n")
    }

    private static func numbers(inLine text: String) -> String {
        let characters = Array(text)
        let kept = Pattern.readsAsSomethingElse.ranges(in: text)
        let atoms = atoms(of: characters).filter { atom in !kept.contains { $0.overlaps(atom.range) } }
        var masks: [Range<Int>] = []
        var index = 0
        while index < atoms.count {
            // A compound: atoms held together by "-", "_" or "/" with letters among them ("INV-2026-0042").
            var last = index
            while last + 1 < atoms.count, let gap = gap(atoms[last], atoms[last + 1], characters), ["-", "_", "/", "–"].contains(gap) { last += 1 }
            let compound = atoms[index...last]
            if compound.contains(where: { !$0.isDigits }) {
                let pieces = compound.map { String(characters[$0.range]) }
                if !(pieces.count > 1 && isASpan(pieces)), looksLikeACode(pieces) {
                    masks.append(compound.first!.range.lowerBound..<compound.last!.range.upperBound)
                }
                index = last + 1
                continue
            }
            // Digits in groups: "+1 (555) 010-4477", "4829 1332".
            var end = index
            while end + 1 < atoms.count, atoms[end + 1].isDigits, let gap = gap(atoms[end], atoms[end + 1], characters),
                  digitGaps.contains(gap) { end += 1 }
            let group = Array(atoms[index...end])
            let isAYearAlone = group.count == 1 && isAYear(String(characters[group[0].range]))
            let digits: [Int] = group.map(\.digits)
            let inOnePiece = digits.max() ?? 0, inAll = digits.reduce(0, +)
            if !isAYearAlone, inOnePiece >= 4 || inAll >= 5 {
                var start = group.first!.range.lowerBound, stop = group.last!.range.upperBound
                while start > 0, "+(#".contains(characters[start - 1]) { start -= 1 }
                // The "(" of "(555) 0134" is in it already; the ")" after the last digit goes with one before the first.
                let span: [Character] = Array(characters[start..<stop])
                let opened = span.filter { $0 == "(" }.count, closed = span.filter { $0 == ")" }.count
                if opened > closed, stop < characters.count, characters[stop] == ")" { stop += 1 }
                masks.append(start..<stop)
            }
            index = end + 1
        }
        var out = characters
        for mask in masks.reversed() { out.replaceSubrange(mask, with: Array(number)) }
        return String(out)
    }

    private static let digitGaps: Set<String> = [
        " ", "-", "–", "—", ".", "/", "·", "|", "_", ")", ") ", ")-", " (", "(", "-(", " - ", " – ", " · ", " / ", " | ",
    ]

    private static func atoms(of characters: [Character]) -> [Atom] {
        var atoms: [Atom] = []
        var index = 0
        while index < characters.count {
            guard isLetter(characters[index]) || isDigit(characters[index]) else { index += 1; continue }
            let start = index
            var digits = 0
            while index < characters.count, isLetter(characters[index]) || isDigit(characters[index]) {
                if isDigit(characters[index]) { digits += 1 }
                index += 1
            }
            atoms.append(Atom(range: start..<index, digits: digits))
        }
        return atoms
    }

    /// Of an alphabet that codes are made of, Latin to Cyrillic. A number stands inside a sentence of Chinese or Japanese
    /// without a space ("買5個牛奶"), and the sentence is not a code.
    private static func isLetter(_ character: Character) -> Bool {
        character.isLetter && character.unicodeScalars.first!.value < 0x0590
    }

    private static func isDigit(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        return scalars.count == 1 && scalars.first!.properties.numericType == .decimal
    }

    /// What stands between two neighbours, when it is short enough to hold them together.
    private static func gap(_ a: Atom, _ b: Atom, _ characters: [Character]) -> String? {
        let between = a.range.upperBound..<b.range.lowerBound
        return between.count <= 3 ? String(characters[between]) : nil
    }

    private static func isAYear(_ text: String) -> Bool {
        guard text.count == 4, let year = Int(text) else { return false }
        return (1900...2099).contains(year)
    }

    /// A word of letters and digits, or several held together, in the shape of an order, a booking, a flight or a key.
    private static func looksLikeACode(_ pieces: [String]) -> Bool {
        // "Budget-2026", "mid-2026", "2026-Q1": a year beside a word is a year.
        let isAWord = { (piece: String) in
            piece.wholeMatch(of: #/[QH][1-4]/#) != nil || (piece.allSatisfy(\.isLetter) && piece.contains(where: \.isLowercase))
        }
        let words = pieces.contains(where: isAWord)
        let counted = pieces.filter { !(words && isAYear($0)) && $0.wholeMatch(of: #/[QH][1-4]/#) == nil }
        if counted.reduce(0, { $0 + $1.filter(isDigit).count }) >= 4 { return true }
        return counted.contains { piece in
            // "X7K9QT": letters and digits by turns. "ABC123": three capitals, then three digits.
            let turns = zip(piece, piece.dropFirst()).filter { isDigit($0) != isDigit($1) }.count
            // "9JPT": a digit, then capitals that are no unit.
            let isAGroup = piece.wholeMatch(of: #/\d{1,2}[A-Z]{3,4}/#) != nil && !isOrdinary(piece)
            return (turns >= 2 && piece.count >= 5) || isAGroup || piece.wholeMatch(of: #/[A-Z]{3,}\d{3,}/#) != nil
        }
    }
}

// MARK: - The patterns

/// A regular expression made once. (`NSRegularExpression`: many times quicker than `Regex` over a long description.)
private struct Pattern {
    let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
        // Every pattern here is a constant that the tests run.
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func replace(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// `replacement` gets the match and its groups ("" for one that took no part).
    func replace(in text: String, _ replacement: ([String]) -> String) -> String {
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let place = Range(match.range, in: out) else { continue }
            out.replaceSubrange(place, with: replacement((0..<match.numberOfRanges).map { group in
                Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
            }))
        }
        return out
    }

    func isIn(_ text: String) -> Bool { regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }

    /// The matches as character offsets.
    func ranges(in text: String) -> [Range<Int>] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            return start..<(start + text.distance(from: range.lowerBound, to: range.upperBound))
        }
    }

    // What must not meet in one answer (`parted`)
    static let codeWord = Pattern(#"(?<![\p{L}\p{N}])(?:codes?|pins?|otps?|passcodes?|combinations?|verification|security|2fa|one[ \-]time|c[oó]digos?|codices?|claves?|код|kods?)(?!\p{L})"#)
    static let mix = Pattern(#"(?<![\p{L}\p{N}])(?=[A-Za-z\d]*\d)(?=[A-Za-z\d]*[A-Za-z])[A-Za-z\d]{4,12}(?![\p{L}\p{N}])"#)

    // Links
    static let markdownLink = Pattern(#"\[([^\[\]\n]+)\]\([^()\s]+\)"#)
    static let schemeLink = Pattern(#"(?<![\p{L}\p{Nd}])(?:[a-z][a-z0-9+.\-]*://|(?:mailto|tel|sms|facetime|data|javascript):)\S+"#)
    static let mailAddress = Pattern(#"(?<![\p{L}\p{Nd}._%+\-])[\p{L}\p{Nd}._%+\-]++@[\p{L}\p{Nd}\-]+(?:\.[\p{L}\p{Nd}\-]+)+"#)
    static let ipAddress = Pattern(#"(?<![\p{L}\p{Nd}.])(?:\d{1,3}\.){3}\d{1,3}(?!\d|\.\d)(?::\d+)?(?:/\S*)?"#)
    static let bareDomain = Pattern(#"(?<![\p{L}\p{Nd}@/._\-])(?:[\p{L}\p{Nd}](?:[\p{L}\p{Nd}\-]*[\p{L}\p{Nd}])?\.)+\p{L}{2,}(?![\p{L}\p{Nd}])(?::\d+)?(?:[/?#]\S*)?"#)

    // Keys: the well-known openings, a certificate's, and any long run of letters and digits together.
    static let keyShape = Pattern(
        #"-----BEGIN[\s\S]*|(?<![\p{L}\p{Nd}])(?:(?:sk|pk|rk)[-_][\w\-]{8,}|gh[opsur]_\w{8,}|github_pat_\w{8,}|gl(?:pat|dt)-[\w\-]{8,}|xox[a-z]-[\w\-]{8,}|xapp-[\w\-]{8,}|AKIA[0-9A-Z]{8,}|AIza[\w\-]{8,}|eyJ[\w\-]{8,}(?:\.[\w\-]+)*|whsec_\w{8,}|npm_\w{8,})|(?<![\w+/=\-])(?=[\w+/=\-]*\d)(?=[\w+/=\-]*[a-z])[\w+/=\-]{20,}"#)

    // Secrets. `secret` are words for one; `code` are words that may be about something else ("review the code").
    private static let secret = #"(?:pass\s?word|passwd|pwd|pass\s?code|pass\s?phrase|pin(?:\s?(?:code|number))?|otp|puk|cv[vc]|csc|(?:seed|recovery)\s?phrase|mnemonic|(?:api|access|private|secret|recovery|licen[cs]e|product|activation|security|set-?up|wi-?fi|wpa)\s?key|(?:access|auth|bearer|refresh|api)\s?token|ssn|social\s?security(?:\s?number)?|iban|sort\s?code|secret(?:\s?word)?)s?"#
    private static let code = #"(?:code|combo|combination|key|token|log-?in|username|user\s?id|pass|pw|creds?|credentials?)s?"#
    private static let quotes = #"["'“‘”’(#]{0,2}"#
    static let secretAfterMark = Pattern(#"\b("# + secret + #")["'”’)]{0,2}\s*(?:[:=]|->|→)[^\n]*(?:(?<=[:=>→])\n[^\n]*)?"#)
    /// The word, then what follows its mark, on its line or alone under it.
    static let codeAfterMark = Pattern(#"\b("# + code + #")["'”’)]{0,2}\s*(?:[:=]|->|→)([^\n]*(?:(?<=[:=>→])\n[^\n]*)?)"#)
    static let secretAfterDash = Pattern(#"\b("# + secret + #")["'”’)]{0,2}\s+[-–—]\s+([^\n]+)"#)
    static let codeAfterDash = Pattern(#"\b("# + code + #")["'”’)]{0,2}\s+[-–—]\s+([^\n]+)"#)
    /// A line that ends by naming several: the lines under it are they.
    static let listHeading = Pattern(#"\b(?:codes|passwords|pass\s?codes|log-?ins|usernames|credentials|creds|(?:licen[cs]e|recovery|backup|api|access|product|activation|security|ssh|encryption|wi-?fi|wpa|secret|private)\s(?:keys|pins|tokens|combinations))["'”’)]{0,2}\s*(?:[:=\-–]|->|→)?\s*$"#)
    static let markAtTheEnd = Pattern(#"(?:[:=\-–]|->|→)\s*$"#)
    static let secretsHeading = Pattern(#"\b(?:secrets|tokens)["'”’)]{0,2}\s*$"#)
    /// With or without a mark: nobody says these of anything else, where "codes" may be about something to do.
    static let passwordsHeading = Pattern(#"\b(?:passwords|pass\s?codes|log-?ins|usernames|credentials|creds)["'”’)]{0,2}\s*$"#)
    /// The same words by themselves are things one packs, buys or finds.
    static let thingsHeading = Pattern(#"^(?:\W|\d+[.)]\s)*(?:(?:my|the|our|your|all|spare|car|house|office|door|[\w’']+[’']s?)\s+)*(?:keys|pins|tokens|secrets|combinations)["'”’)]{0,2}\s*(?:[:=\-–]|->|→)?\s*$"#)
    static let thing = Pattern(#"^(?:key|token|combo|combination)s?$"#)
    /// Four capitals or more by themselves.
    static let capitals = Pattern(#"(?<![\p{L}\p{N}])[A-Z]{4,}(?![\p{L}\p{N}])"#, [])
    static let phraseHeading = Pattern(#"\b(?:(?:seed|recovery)\s?(?:phrase|words)|pass\s?phrase|mnemonic)s?["'”’)]{0,2}\s*(?:[:=\-–]|->|→)?\s*$"#)
    static let secretAfterIs = Pattern(#"\b("# + secret + #")["'”’)]{0,2}\s+(?:is|was|are|were)\b[^\n]*"#)
    /// A word with a digit in it, or all in capitals, with the groups of capitals after it.
    private static let value = #"(?:(?=\S*\d)[^\s,;]+|(?-i:[A-Z]{4,}(?:[ \-][A-Z0-9]{4,})*)\b)"#
    static let codeAfterIs = Pattern(#"\b("# + code + #")["'”’)]{0,2}\s+(?:is|was|are|were)\s+"# + quotes + value + #"[^\n]*"#)
    static let secretThenValue = Pattern(#"\b("# + secret + #")\s+"# + quotes + "(?:" + groups + "|" + value + ")" + more)
    static let secretThenGroups = Pattern(#"\b("# + secret + #")\s+((?-i:[a-z0-9]{4,6}(?: [a-z0-9]{4,6})+))(?![\p{L}\p{N}\-])"#)
    static let secretThenNumber = Pattern(#"\b("# + secret + "|" + code + #")\s+"# + NSRegularExpression.escapedPattern(for: ClaudeAskMask.number))
    /// The next groups of the same key: short, with a digit, and no time or day.
    private static let more = #"(?:[ \-](?!\d{1,2}(?:st|nd|rd|th|am|pm)\b)(?=[a-z\d]*\d)(?=[a-z\d]*[a-z])[a-z\d]{3,8}(?![\p{L}\d:]))*"#
    /// After a word that may be about something else: three digits, or letters and digits, or capitals.
    static let codeThenValue = Pattern(#"\b("# + code + #")\s+"# + quotes + #"(?!\d{1,2}(?:st|nd|rd|th|am|pm)\b|\d{1,2}:\d{2})(?:"# + groups + "|" + threeDigits + #"|(?=[^\s,;]*\d)(?=[^\s,;]*[a-z])[^\s,;]+|(?-i:[A-Z]{4,}(?:[ \-][A-Z0-9]{4,})*)\b)"# + more)
    /// "48 29 13", "12-34".
    private static let groups = #"\d{1,4}(?:[\s.\-–]\d{1,4})+(?!\d)"#
    private static let threeDigits = #"(?=[^\s,;]*\d[^\s,;]*\d[^\s,;]*\d)[^\s,;]+"#

    // An order, a booking, an account, by its name.
    private static let separated = #"(?:\s*[:#]\s*|\s+)"#
    static let referenceThenLetters = Pattern(#"\b((?:booking|reservation|confirmation|reference|ref|pnr|locator)\.?(?:\s?(?:number|no\.?|code))?|licen[cs]e|serial|activation|registration|voucher|coupon)"# + separated + #"(?-i:[A-Z]{5,}|[A-Z]{4,}(?:[ \-][A-Z]{4,})+)\b"#)
    private static let units = #"(?:[gtmk]b(?:ps)?|k?g|mg|m?l|cl|[mck]?m|in(?:ch(?:es)?)?|ft|yd|mi|lbs?|oz|k?wh?|m?ah?|v|[kmg]?hz|fps|rpm|mph|kph|psi|dpi|btu|pcs|pc|pack|xl|k|x\d*|h|hrs?|mins?|s(?:ec)?|d(?:ays?)?|w(?:eeks?)?|y(?:ears?)?|%)"#
    /// "10am", "500ml", "3rd", "8feb"; and a word with its number, "day3", "iPhone16", which in capitals may be a code.
    static let ordinaryPiece = Pattern(#"^(?:\d+(?:st|nd|rd|th|[ap]m?|"# + units + #"|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|(?-i:[A-Za-z]?[a-z]{2,}[A-Za-z]*)\d{1,3})$"#)
    /// Never a year, a time, a price or thousands after one ("tickets 2026", "ticket 10:30", "invoice $1,250"), nor so many
    /// of something ("card 128GB", and "Order 100 cards", which tells someone to).
    static let referenceThenValue = Pattern(#"\b((?:order|invoice|booking|reservation|confirmation|reference|ref|tracking|account|acct|routing|member(?:ship)?|customer|policy|passport|licen[cs]e|serial|case|ticket|claim|card|pnr|locator|isbn|imei|vin)\.?(?:\s?(?:number|no\.?|id))?)"# + separated + #"(?!(?:19|20)\d{2}\b|\d{1,2}:\d{2}|\p{Sc}|\d{1,3},\d{3}|\d+\s?"# + units + #"(?![\p{L}\d]))(?!(?<=^order\s|\norder\s)\d{1,3}\s\p{L})"# + threeDigits)

    // Numbers written another way (`reworded`).
    private static let year = #"(?:19|20)\d{2}"#
    static let isoDate = Pattern(#"(?<![\d\-])("# + year + #")-(\d{1,2})-(\d{1,2})(?![\d\-])"#)
    static let numericDate = Pattern(#"(?<![\d/.])(\d{1,2})([/.])(\d{1,2})\2("# + year + #"|\d{2})(?!\d|[/.]\d)"#)
    static let spokenDate = Pattern(#"\b((?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)\.?\s(\d{1,2})(?:st|nd|rd|th)?,?\s("# + year + #")(?!\d)"#)
    static let yearSpan = Pattern(#"(?<![\d\-])("# + year + #")\s?[\-–/]\s?("# + year + #"|\d{2})(?![\d\-/])"#)
    static let amount = Pattern(#"(\p{Sc}\s?)(\d{4,9})([.,]\d{1,2})?(?![\d,])"#)
    static let amountBeforeSign = Pattern(#"(?<![\p{L}\d.,/\-])(\d{4,9})([.,]\d{1,2})?(?=\s?(?:\p{Sc}|(?:dollars?|euros?|pounds?|usd|eur|gbp)\b))"#)
    static let count = Pattern(#"(?<![\p{L}\d.,/\-])(\d{4,6})\s?(mah|ml|kg|mg|g|km|m|mi|ft|lbs?|kwh|kw|w|steps?|words?|pages?|calories|kcal|people|guests?|miles?|met(?:er|re)s?|minutes?|mins?|hours?)\b"#)
    static let accountShape = Pattern(#"(?<![\p{L}\p{N}])([a-z]{2})(\d{2})(?=(?: ?[a-z\d]{4}){2})"#)
    static let looseDigits = Pattern(#"\d(?:[^\p{L}\p{N}]{0,2}\d){5,}"#)
    /// What stands between two numbers with a space or a line's end in it; and without, "10:30", "2.5" and "1,250" aside.
    static let spaceBetweenNumbers = Pattern(#"(?<=\d)(?:\s[^\p{L}\p{N}]?|[^\p{L}\p{N}\s]\s)(?=\d)"#)
    static let markBetweenNumbers = Pattern(#"(?<=\d)(?![:.,]\d)[^\p{L}\p{N}\s]{1,2}(?=\d)"#)
    static let cents = Pattern(#"((?<![\d,.])\d{1,3}(?:,\d{3})+)\.(\d{2})(?![\d.,]\d|\d)"#)
    static let millions = Pattern(#"(?<![\d,.])(\d{1,3}(?:,\d{3})+),(\d{3})(?![\d,]\d|\d)"#)
    static let timeSpan = Pattern(#"(?<![\d:.])(\d{1,2}:\d{2}(?:\s?[ap]\.?m\b)?)\s?[\-–—]\s?(\d{1,2}:\d{2})(?![\d:])"#)
    /// "12 1,000 ml", with the word before it.
    static let countOfThousands = Pattern(#"((?:(?<![\p{L}\d])[\p{L}’']+\s)?)(?<![\d.,:/\-])(\d{1,3})\s(\d{1,3}(?:,\d{3})+)(?=\s\p{L})"#)
    static let size = Pattern(#"(?<![\p{L}\d])(\d{1,3})x(\d{1,3})(?:x(\d{1,3}))?("# + units + #")?(?![\p{L}\d])"#)
    static let unitAtNumber = Pattern(#"(?<![\p{L}\d])(?=[\p{L}\d]{4})(\d{1,3})(?!(?:st|nd|rd|th)\b)([a-zÀ-ɏ]+)(?![\p{L}\d])"#)

    /// Numbers a person reads as something else: a time, a price, thousands, a size, a version (with its build after it
    /// it is as long as a code), a decade.
    static let readsAsSomethingElse = Pattern([
        #"(?<![\d:.])\d{1,2}:\d{2}(?::\d{2})?(?:\s?[ap]\.?m\b)?(?![\d:])"#,
        #"(?<![\p{L}\d.\-])\d{1,2}\s?[ap]\.?m\b"#,
        #"\p{Sc}\s?\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?(?![\d,])"#,
        #"(?<![\d,.])\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?(?!\d)"#,
        #"(?<![\p{L}\d])\d{1,3}x\d{1,3}(?:x\d{1,3})?(?![\p{L}\d])"#,
        #"(?<![\p{L}\d.])v?(?=[\d.]*(?<!\d)\d(?!\d))\d{1,2}\.\d{1,2}\.\d{1,2}(?!\d|\.\d|\s?\(\d)"#,
        #"(?<![\p{L}\d])(?:19|20)?\d0s(?![\p{L}\d])"#,
    ].map { "(?:" + $0 + ")" }.joined(separator: "|"))

    /// Pieces held together by "-", "–" or "_".
    static let joinedGroups = Pattern(#"(?<![\p{L}\p{N}])[\p{L}\p{N}]{1,12}(?:[-–_][\p{L}\p{N}]{1,12})+(?![\p{L}\p{N}])"#)
    /// Begins as a word can: a vowel, or consonants that stand together before one.
    static let sayable = Pattern("^(?:[BCDFGHJKLMNPRSTVWXYZ]|BL|BR|CH|CL|CR|DR|DW|FL|FR|GH|GL|GN|GR|KN|PH|PL|PR|PS|QU|RH|SC|SCH|SCR|SH|SHR|SK|SL|SM|SN|SP|SPL|SPR|SQU|ST|STR|SW|TH|THR|TR|TW|WH|WR)?[AEIOUY]", [])
    /// Letters and digits that everybody knows together.
    static let knownMix = Pattern("^(?:mp[34]s?|[ailk]1[018][ny]|[hx]26[45]|[bp]2[bcp]s?|\\dx\\ds?|\\d0s)$")
    /// Three groups or more of small letters and digits, a space between them.
    static let spacedSmallLetters = Pattern(#"(?<![\p{L}\p{N}\-])[a-z0-9]{4,6}(?: [a-z0-9]{4,6}){2,}(?![\p{L}\p{N}\-])"#, [])
    /// Three groups or more of capitals and digits, a space between them.
    static let spacedCapitals = Pattern(#"(?<![\p{L}\p{N}\-])[A-Z0-9]{4,6}(?: [A-Z0-9]{4,6}){2,}(?![\p{L}\p{N}\-])"#, [])

    /// A group of two to six letters and digits, with a digit in it or all in capitals.
    private static let group = #"(?<![A-Za-z0-9])(?:(?=[A-Za-z]*\d)[A-Za-z0-9]{2,6}|[A-Z]{2,6})(?![A-Za-z0-9])"#
    static let shortGroup = Pattern(group, [])
    static let shortGroups = Pattern(group + #"(?:(?: ?[-–—·|] ?|, ?| )"# + group + "){2,}", [])

    /// "four eight two nine": three digits or more said in words.
    static let spelledDigits = Pattern(#"\b(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)(?:[\s,\-]+(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)\b){2,}"#)
}
