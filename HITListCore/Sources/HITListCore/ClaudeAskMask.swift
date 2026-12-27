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
/// 3. **What is said to be a secret** is "(hidden)": all that follows "password is", "PIN:", "login =" on its line, the
///    word after "password", "PIN", "code", "token" and the like when it has a digit or is all capitals, and anything in
///    the shape of a key. "Change the bank password" says none and stays.
///
/// And some words are only written another way, because as they stand they have the shape of a code: "2026-12-26" is
/// "26 Dec 2026", "$1250" is "$1,250", "250g" is "250 g", and "CALL MOM NOW", three groups of capitals, is "Call Mom Now".
/// So a title may come back from Claude a little changed, and `ClaudeAsk` looks for it in this form too.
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
        out = secrets(in: out)
        out = reworded(out)
        out = numbers(in: out)
        out = references(in: out)
        out = Pattern.spelledDigits.replace(in: out, with: number)
        out = groups(in: out)
        return limit.map { cut(out, to: $0) } ?? out
    }

    /// Whether `text` holds one of the masks, as Claude hands back a title it was given: written into a task it would
    /// take the place of what it stands for.
    public static func holdsAMask(_ text: String) -> Bool {
        [link, number, hidden].contains { text.range(of: $0, options: .caseInsensitive) != nil }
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
        out = Pattern.secretAfterIs.replace(in: out, with: "$1 " + hidden)
        out = Pattern.codeAfterIs.replace(in: out, with: "$1 " + hidden)
        out = Pattern.secretThenValue.replace(in: out, with: "$1 " + hidden)
        return Pattern.codeThenValue.replace(in: out, with: "$1 " + hidden)
    }

    /// An order, a booking or an account by its name, too short for `numbers` ("order 113", "booking ref QWERTY").
    static func references(in text: String) -> String {
        let out = Pattern.referenceThenLetters.replace(in: text, with: "$1 " + number)
        return Pattern.referenceThenValue.replace(in: out, with: "$1 " + number)
    }

    // MARK: - Numbers that are something else

    /// Dates in words, thousands with their comma, a unit apart from its number.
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
        return Pattern.unitAtNumber.replace(in: out, with: "$1 $2")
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

    static func numbers(in text: String) -> String {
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
                if looksLikeACode(compound.map { String(characters[$0.range]) }) {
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
        " ", "\n", "-", "–", "—", ".", "/", "·", "|", "_", ")", ") ", ")-", " (", "(", "-(", " - ", " – ", " · ", " / ", " | ",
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
            return (turns >= 2 && piece.count >= 5) || piece.wholeMatch(of: #/[A-Z]{3,}\d{3,}/#) != nil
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

    /// The matches as character offsets.
    func ranges(in text: String) -> [Range<Int>] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            return start..<(start + text.distance(from: range.lowerBound, to: range.upperBound))
        }
    }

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
    private static let secret = #"(?:pass\s?word|passwd|pwd|pass\s?code|pass\s?phrase|pin(?:\s?(?:code|number))?|otp|puk|cv[vc]|csc|(?:seed|recovery)\s?phrase|mnemonic|(?:api|access|private|secret|recovery|licen[cs]e|product|activation|security|wi-?fi|wpa)\s?key|(?:access|auth|bearer|refresh|api)\s?token|ssn|social\s?security(?:\s?number)?|iban|sort\s?code|secret(?:\s?word)?)s?"#
    private static let code = #"(?:code|combo|combination|key|token|log-?in|username|user\s?id|pass|pw|creds?|credentials?)s?"#
    private static let quotes = #"["'“‘”’(#]{0,2}"#
    static let secretAfterMark = Pattern(#"\b("# + secret + "|" + code + #")["'”’)]{0,2}\s*(?:[:=]|->|→)[^\n]*(?:(?<=[:=>→])\n[^\n]*)?"#)
    static let secretAfterIs = Pattern(#"\b("# + secret + #")["'”’)]{0,2}\s+(?:is|was|are|were)\b[^\n]*"#)
    /// A word with a digit in it, or all in capitals.
    private static let value = #"(?:(?=\S*\d)[^\s,;]+|(?-i:[A-Z]{4,})\b)"#
    static let codeAfterIs = Pattern(#"\b("# + code + #")["'”’)]{0,2}\s+(?:is|was|are|were)\s+"# + quotes + value + #"[^\n]*"#)
    static let secretThenValue = Pattern(#"\b("# + secret + #")\s+"# + quotes + "(?:" + groups + "|" + value + ")")
    /// After a word that may be about something else: three digits, or letters and digits, or capitals.
    static let codeThenValue = Pattern(#"\b("# + code + #")\s+"# + quotes + #"(?!\d{1,2}(?:st|nd|rd|th|am|pm)\b|\d{1,2}:\d{2})(?:"# + groups + "|" + threeDigits + #"|(?=[^\s,;]*\d)(?=[^\s,;]*[a-z])[^\s,;]+|(?-i:[A-Z]{4,})\b)"#)
    /// "48 29 13", "12-34".
    private static let groups = #"\d{1,4}(?:[\s.\-–]\d{1,4})+(?!\d)"#
    private static let threeDigits = #"(?=[^\s,;]*\d[^\s,;]*\d[^\s,;]*\d)[^\s,;]+"#

    // An order, a booking, an account, by its name.
    private static let separated = #"(?:\s*[:#]\s*|\s+)"#
    static let referenceThenLetters = Pattern(#"\b((?:booking|reservation|confirmation|reference|ref|pnr|locator)\.?(?:\s?(?:number|no\.?|code))?)"# + separated + #"(?-i:[A-Z]{5,})\b"#)
    /// Never a year, a time, a price or thousands after one ("tickets 2026", "ticket 10:30", "invoice $1,250").
    static let referenceThenValue = Pattern(#"\b((?:order|invoice|booking|reservation|confirmation|reference|ref|tracking|account|acct|routing|member(?:ship)?|customer|policy|passport|licen[cs]e|serial|case|ticket|claim|card|pnr|locator|isbn|imei|vin)\.?(?:\s?(?:number|no\.?|id))?)"# + separated + #"(?!(?:19|20)\d{2}\b|\d{1,2}:\d{2}|\p{Sc}|\d{1,3},\d{3})"# + threeDigits)

    // Numbers written another way (`reworded`).
    private static let year = #"(?:19|20)\d{2}"#
    static let isoDate = Pattern(#"(?<![\d\-])("# + year + #")-(\d{1,2})-(\d{1,2})(?![\d\-])"#)
    static let numericDate = Pattern(#"(?<![\d/.])(\d{1,2})([/.])(\d{1,2})\2("# + year + #"|\d{2})(?!\d|[/.]\d)"#)
    static let spokenDate = Pattern(#"\b((?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)\.?\s(\d{1,2})(?:st|nd|rd|th)?,?\s("# + year + #")(?!\d)"#)
    static let yearSpan = Pattern(#"(?<![\d\-])("# + year + #")\s?[\-–/]\s?("# + year + #"|\d{2})(?![\d\-/])"#)
    static let amount = Pattern(#"(\p{Sc}\s?)(\d{4,9})([.,]\d{1,2})?(?![\d,])"#)
    static let amountBeforeSign = Pattern(#"(?<![\p{L}\d.,/\-])(\d{4,9})([.,]\d{1,2})?(?=\s?(?:\p{Sc}|(?:dollars?|euros?|pounds?|usd|eur|gbp)\b))"#)
    static let count = Pattern(#"(?<![\p{L}\d.,/\-])(\d{4,6})\s?(mah|ml|kg|mg|g|km|m|mi|ft|lbs?|kwh|kw|w|steps?|words?|pages?|calories|kcal|people|guests?|miles?|met(?:er|re)s?|minutes?|mins?|hours?)\b"#)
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

    /// A group of two to six letters and digits, with a digit in it or all in capitals.
    private static let group = #"(?<![A-Za-z0-9])(?:(?=[A-Za-z]*\d)[A-Za-z0-9]{2,6}|[A-Z]{2,6})(?![A-Za-z0-9])"#
    static let shortGroup = Pattern(group, [])
    static let shortGroups = Pattern(group + #"(?:(?: ?[-–—·|] ?|, ?| )"# + group + "){2,}", [])

    /// "four eight two nine": three digits or more said in words.
    static let spelledDigits = Pattern(#"\b(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)(?:[\s,\-]+(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)\b){2,}"#)
}
