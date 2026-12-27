import Foundation

/// A task's words as "Ask HITList" may say them (brief 216): plain, on their lines, and without anything Claude Duet
/// would take for a link, a code, a key or a password, since it hides the whole result for one of those. A masked word
/// costs a word of one title; a missed one costs the day's list. So the rule leans to masking:
///
/// 1. **A link or an address** is "(link)": anything with "://" or "mailto:", an e-mail address, an IP address, and a
///    bare name with a domain's ending ("example.com/a", "notes.md" too).
/// 2. **A number with four digits or more** is "(number)", its groups counted together ("555-0134", "978-0-14-…"), and so
///    is a word that mixes letters and digits the way an order, a booking or a flight does ("UA1182", "X7K9QT"). What a
///    person reads as something else stays: a year, a time, a date, a price, "10,000", "5000 steps", "0.9.24",
///    "iPhone 16", "WWDC26". Five digits in groups are a number too; four in small groups are not ("pages 10-25").
/// 3. **What is said to be a secret** is "(hidden)": all that follows "password is", "PIN:", "login =" on its line, the
///    word after "password", "PIN", "code", "token" and the like when it has a digit or is all capitals, and anything in
///    the shape of a key. "Change the bank password" says none and stays.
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
        out = numbers(in: out)
        out = references(in: out)
        out = Pattern.spelledDigits.replace(in: out, with: number)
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
        out = Pattern.schemeLink.replace(in: out) { match in link + endMarks(of: match) }
        out = Pattern.mailAddress.replace(in: out, with: link)
        out = Pattern.ipAddress.replace(in: out, with: link)
        return Pattern.bareDomain.replace(in: out) { match in
            let name = match.prefix { !"/:?#".contains($0) }
            guard let ending = name.split(separator: ".").last, domainEndings.contains(ending.lowercased()) else { return match }
            return link + endMarks(of: match)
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
            if isANumber(group, characters) {
                var start = group.first!.range.lowerBound, stop = group.last!.range.upperBound
                while start > 0, "+(#".contains(characters[start - 1]) { start -= 1 }
                if characters[start..<stop].filter({ $0 == "(" }).count > characters[start..<stop].filter({ $0 == ")" }).count,
                   stop < characters.count, characters[stop] == ")" { stop += 1 }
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
            guard characters[index].isLetter || isDigit(characters[index]) else { index += 1; continue }
            let start = index
            var digits = 0
            while index < characters.count, characters[index].isLetter || isDigit(characters[index]) {
                if isDigit(characters[index]) { digits += 1 }
                index += 1
            }
            atoms.append(Atom(range: start..<index, digits: digits))
        }
        return atoms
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

    /// Four digits in one piece, or five in all; a year alone, or beside one small number ("week 52 2026"), is neither.
    private static func isANumber(_ group: [Atom], _ characters: [Character]) -> Bool {
        let years = group.filter { isAYear(String(characters[$0.range])) }.count
        if years == group.count { return false }
        if group.count == 2, years == 1, group.contains(where: { $0.digits <= 2 }), characters[group[0].range.upperBound] == " " { return false }
        return group.contains { $0.digits >= 4 } || group.reduce(0) { $0 + $1.digits } >= 5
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

    func replace(in text: String, _ replacement: (String) -> String) -> String {
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text), let place = Range(match.range, in: out) else { continue }
            out.replaceSubrange(place, with: replacement(String(text[range])))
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

    /// Numbers a person reads as something else: a time, a date, a span of years, a price, thousands, a count of
    /// something, a size, a version.
    static let readsAsSomethingElse = Pattern([
        #"(?<![\d:.])\d{1,2}:\d{2}(?::\d{2})?(?:\s?[ap]\.?m\b)?(?![\d:])"#,
        #"(?<![\p{L}\d.\-])\d{1,2}\s?[ap]\.?m\b"#,
        #"(?<![\d\-])(?:19|20)\d{2}-(?:0?[1-9]|1[0-2])-(?:0?[1-9]|[12]\d|3[01])(?![\d\-])"#,
        #"(?<![\d/.])(?:0?[1-9]|[12]\d|3[01])([/.])(?:0?[1-9]|[12]\d|3[01])\1(?:(?:19|20)\d{2}|\d{2})(?![\d]|[/.]\d)"#,
        #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s\d{1,2}(?:st|nd|rd|th)?,?\s(?:19|20)\d{2}(?!\d)"#,
        #"(?<![\d\-])(?:19|20)\d{2}\s?[\-–/]\s?(?:(?:19|20)\d{2}|\d{2})(?![\d\-/])"#,
        #"\p{Sc}\s?\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?(?!\d)"#,
        #"\p{Sc}\s?\d{1,6}(?:[.,]\d{1,2})?(?![\d,])"#,
        #"(?<![\p{L}\d.,/\-])\d{1,6}(?:[.,]\d{1,2})?\s?(?:\p{Sc}|(?:dollars?|euros?|pounds?|usd|eur|gbp)\b)"#,
        #"(?<![\d,.])\d{1,3}(?:,\d{3})+(?!\d)"#,
        #"(?<![\p{L}\d.,/\-])\d{1,4}\s?(?:mah|ml|cl|kg|mg|g|km|cm|mm|mi|ft|lbs?|oz|[kmgt]b|kwh|kw|wh|w|v|hz|fps|p|k|px|pts?|steps?|words?|pages?|calories|kcal|hours?|hrs?|minutes?|mins?|days?|weeks?|miles?|met(?:er|re)s?|people|guests?|percent)\b"#,
        #"(?<![\p{L}\d])\d{1,3}x\d{1,3}(?:x\d{1,3})?(?![\p{L}\d])"#,
        #"(?<![\p{L}\d.])(?=[\d.]*(?<!\d)\d(?!\d))\d{1,2}\.\d{1,2}\.\d{1,2}(?![\d]|\.\d)"#,
    ].map { "(?:" + $0 + ")" }.joined(separator: "|"))

    /// "four eight two nine": three digits or more said in words.
    static let spelledDigits = Pattern(#"\b(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)(?:[\s,\-]+(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)\b){2,}"#)
}
