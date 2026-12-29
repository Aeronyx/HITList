import Foundation

/// Reads one line's words: which letters are shown, and with what style and link.
///
/// The marks are paired as CommonMark pairs them (a stack of openers, one pass, no going back), so that what Todoist and Claude write
/// reads as they meant it; what counts as a mark at all is more lenient, and what pairs with nothing is a letter.
struct NotesInline {
    /// A stretch of the line, in its order.
    private struct Token {
        enum Kind { case text, code, run, tag, open, close, address }
        var kind: Kind
        /// What is shown of it, unless it turns out to be a mark.
        var source: Range<Int>
        /// What begins and what ends here, by `Style`.
        var opens = SIMD4<Int32>(repeating: 0)
        var closes = SIMD4<Int32>(repeating: 0)
        /// Which of `links` begins here; for an address its own.
        var link = -1
        /// A tag or a bracket that has found its other half.
        var isPaired = false

        // A run of `*`, `_` or `~`.
        var unit: UInt16 = 0
        /// How long it was, and how many of it are still letters.
        var length = 0
        var left = 0
        var canOpen = false
        var canClose = false
        /// The runs before and after it that may still pair.
        var previous = -1
        var next = -1
    }

    /// The four styles that begin and end with marks, as places in a token's counts.
    private enum Style { static let bold = 0, italic = 1, underline = 2, strikethrough = 3 }

    private let units: [UInt16]
    private let range: Range<Int>
    /// Where the words begin: a "\-" or "1\." there is no list.
    private let start: Int

    private var tokens: [Token] = []
    private var links: [String] = []
    private var firstRun = -1
    private var lastRun = -1
    private var brackets: [(token: Int, runBefore: Int)] = []
    /// The tags waiting for their end, by style.
    private var tags: [[Int]] = [[], [], [], []]
    /// The lengths of ticks that no later ones close, so that no stretch is searched twice for them.
    private var openTicks: [Int] = []
    private var textStart = 0

    /// Adds the words of `range` to `shown`, whose spans from `firstSpan` are this line's.
    static func read(_ units: [UInt16], _ range: Range<Int>, start: Int, into shown: inout NotesShown, firstSpan: Int) {
        var i = range.lowerBound
        while i < range.upperBound, !NotesUnit.isOfInterest(units[i]) { i += 1 }
        guard i < range.upperBound else {
            shown.units.append(contentsOf: units[range])
            return
        }
        var line = NotesInline(units: units, range: range, start: start)
        line.tokenize(from: i)
        line.pairRuns(after: -1)
        line.write(into: &shown, firstSpan: firstSpan)
    }

    private init(units: [UInt16], range: Range<Int>, start: Int) {
        self.units = units
        self.range = range
        self.start = start
        textStart = range.lowerBound
    }

    // MARK: - The stretches

    private mutating func tokenize(from first: Int) {
        var i = first
        while i < range.upperBound {
            switch units[i] {
            case NotesUnit.backslash: i = backslashes(at: i)
            case NotesUnit.tick: i = code(at: i)
            case NotesUnit.star, NotesUnit.underscore, NotesUnit.tilde: i = run(at: i)
            case NotesUnit.less: i = tag(at: i)
            case NotesUnit.openBracket:
                flush(to: i)
                brackets.append((tokens.count, lastRun))
                tokens.append(Token(kind: .open, source: i..<i + 1))
                i += 1
                textStart = i
            case NotesUnit.closeBracket: i = closeBracket(at: i)
            case NotesUnit.colon: i = bareAddress(at: i)
            default: i += 1
            }
        }
        flush(to: range.upperBound)
    }

    /// The letters since the last mark become a token.
    private mutating func flush(to end: Int) {
        if textStart < end { tokens.append(Token(kind: .text, source: textStart..<end)) }
        textStart = end
    }

    /// Backslashes mean something only right before a mark: two are one, and an odd one makes the mark a letter. "C:\x" and
    /// "\\server" stand as they are.
    private mutating func backslashes(at i: Int) -> Int {
        var end = i
        while end < range.upperBound, units[end] == NotesUnit.backslash { end += 1 }
        guard Self.isEscapable(units, at: end, backslashesFrom: i, start: start, end: range.upperBound) else { return end }
        let count = end - i
        flush(to: i)
        textStart = i
        flush(to: i + count / 2)
        textStart = end
        return count % 2 == 1 ? end + 1 : end
    }

    /// Whether the unit at `i` is a mark that backslashes from `first` on speak of. At the start of the words so are a list's, a
    /// heading's and a quote's: Todoist writes "2026\. A year" and "\- not an item".
    static func isEscapable(_ units: [UInt16], at i: Int, backslashesFrom first: Int, start: Int, end: Int) -> Bool {
        guard i < end else { return false }
        let unit = units[i]
        if NotesUnit.isMark(unit) { return true }
        if first == start {
            return unit == NotesUnit.dash || unit == NotesUnit.plus || unit == NotesUnit.bullet || unit == NotesUnit.hash
                || unit == NotesUnit.greater
        }
        guard unit == NotesUnit.dot || unit == NotesUnit.closeParenthesis, first > start, first - start <= 9,
              i + 1 == end || NotesUnit.isBlank(units[i + 1]) else { return false }
        return units[start..<first].allSatisfy(NotesUnit.isDigit)
    }

    private mutating func code(at i: Int) -> Int {
        var open = i
        while open < range.upperBound, units[open] == NotesUnit.tick { open += 1 }
        let count = open - i
        guard !openTicks.contains(count) else { return open }
        var k = open
        while k < range.upperBound {
            guard units[k] == NotesUnit.tick else { k += 1; continue }
            var end = k
            while end < range.upperBound, units[end] == NotesUnit.tick { end += 1 }
            guard end - k == count else { k = end; continue }
            flush(to: i)
            // One space at each end only keeps the ticks of the code apart from its marks: "`` `a` ``".
            var inside = open..<k
            if inside.count > 2, units[open] == NotesUnit.space, units[k - 1] == NotesUnit.space,
               units[inside].contains(where: { $0 != NotesUnit.space }) {
                inside = open + 1..<k - 1
            }
            tokens.append(Token(kind: .code, source: inside))
            textStart = end
            return end
        }
        openTicks.append(count)
        return open
    }

    private mutating func run(at i: Int) -> Int {
        let unit = units[i]
        var end = i
        while end < range.upperBound, units[end] == unit { end += 1 }
        let before = i > range.lowerBound ? units[i - 1] : NotesUnit.space
        let after = end < range.upperBound ? units[end] : NotesUnit.space
        var canOpen = !NotesUnit.isSpace(after), canClose = !NotesUnit.isSpace(before)
        switch unit {
        case NotesUnit.star:
            // 5*3*2
            if NotesUnit.isDigit(before), NotesUnit.isDigit(after) { return end }
        case NotesUnit.underscore:
            canOpen = canOpen && !NotesUnit.isWord(before)
            canClose = canClose && !NotesUnit.isWord(after)
        default:
            if end - i != 2 { return end }
        }
        guard canOpen || canClose else { return end }
        flush(to: i)
        var token = Token(kind: .run, source: i..<end)
        token.unit = unit
        token.length = end - i
        token.left = token.length
        token.canOpen = canOpen
        token.canClose = canClose
        token.previous = lastRun
        if lastRun >= 0 { tokens[lastRun].next = tokens.count } else { firstRun = tokens.count }
        lastRun = tokens.count
        tokens.append(token)
        textStart = end
        return end
    }

    private mutating func tag(at i: Int) -> Int {
        if let found = Self.tag(in: units, at: i, end: range.upperBound) {
            flush(to: i)
            var token = Token(kind: .tag, source: i..<found.end)
            if found.isClosing, let opener = tags[found.style].popLast() {
                tokens[opener].isPaired = true
                tokens[opener].opens[found.style] = 1
                token.isPaired = true
                token.closes[found.style] = 1
            } else if !found.isClosing {
                tags[found.style].append(tokens.count)
            }
            tokens.append(token)
            textStart = found.end
            return found.end
        }
        // <https://a.example>
        guard let address = Self.addressInBrackets(in: units, at: i, end: range.upperBound) else { return i + 1 }
        flush(to: i)
        add(address, linked: String(decoding: units[address], as: UTF16.self))
        textStart = address.upperBound + 1
        return textStart
    }

    private mutating func add(_ address: Range<Int>, linked link: String) {
        var token = Token(kind: .address, source: address)
        token.link = links.count
        links.append(link)
        tokens.append(token)
    }

    private mutating func closeBracket(at i: Int) -> Int {
        guard let open = brackets.popLast() else { return i + 1 }
        guard i > tokens[open.token].source.upperBound, i + 1 < range.upperBound, units[i + 1] == NotesUnit.openParenthesis,
              let (address, end) = Self.address(in: units, at: i + 2, end: range.upperBound) else { return i + 1 }
        flush(to: i)
        // Marks inside a link's words pair with each other only.
        pairRuns(after: open.runBefore)
        tokens[open.token].isPaired = true
        tokens[open.token].link = links.count
        links.append(address)
        tokens.append(Token(kind: .close, source: i..<i + 1, isPaired: true))
        // There are no links in links.
        brackets.removeAll()
        textStart = end
        return end
    }

    /// An http or https address as it stands in the words, found at its colon.
    private mutating func bareAddress(at colon: Int) -> Int {
        guard let found = Self.bareAddress(in: units, at: colon, from: max(textStart, range.lowerBound), end: range.upperBound) else {
            return colon + 1
        }
        flush(to: found.lowerBound)
        // A mark in it may be written "\_": the letters are the address.
        var pieces: [Range<Int>] = [], from = found.lowerBound
        for i in found where units[i] == NotesUnit.backslash {
            pieces.append(from..<i)
            from = i + 1
        }
        pieces.append(from..<found.upperBound)
        let index = links.count
        links.append(String(decoding: pieces.flatMap { units[$0] }, as: UTF16.self))
        for piece in pieces where !piece.isEmpty {
            var token = Token(kind: .address, source: piece)
            token.link = index
            tokens.append(token)
        }
        textStart = found.upperBound
        return found.upperBound
    }

    // MARK: - Pairs of marks

    /// Pairs the runs that come after `bottom` (a token, -1 for the line's start), and takes them off the list: CommonMark's
    /// "process emphasis".
    private mutating func pairRuns(after bottom: Int) {
        var closer = bottom >= 0 ? tokens[bottom].next : firstRun
        // Below which no opener for such a closer was found: what keeps this one pass.
        var floors = [Int](repeating: bottom, count: 13)
        while closer >= 0 {
            guard tokens[closer].canClose else { closer = tokens[closer].next; continue }
            let run = tokens[closer]
            let key = run.unit == NotesUnit.tilde ? 12 : (run.unit == NotesUnit.star ? 0 : 6) + (run.canOpen ? 3 : 0) + run.length % 3
            var opener = run.previous
            while opener > floors[key], !pairs(tokens[opener], run) { opener = tokens[opener].previous }
            guard opener > floors[key] else {
                floors[key] = run.previous
                let next = run.next
                if !run.canOpen { drop(closer) }
                closer = next
                continue
            }
            let count = tokens[opener].left >= 2 && run.left >= 2 ? 2 : 1
            let style = run.unit == NotesUnit.tilde ? Style.strikethrough : count == 2 ? Style.bold : Style.italic
            tokens[opener].left -= count
            tokens[opener].opens[style] += 1
            tokens[closer].left -= count
            tokens[closer].closes[style] += 1
            // What stands between them pairs with nothing any more.
            tokens[opener].next = closer
            tokens[closer].previous = opener
            if tokens[opener].left == 0 { drop(opener) }
            if tokens[closer].left == 0 {
                let next = tokens[closer].next
                drop(closer)
                closer = next
            }
        }
        lastRun = bottom
        if bottom >= 0 { tokens[bottom].next = -1 } else { firstRun = -1 }
    }

    /// Whether `opener` may pair with `closer`; the rule of three tells "*a**b**c*" from three pairs.
    private func pairs(_ opener: Token, _ closer: Token) -> Bool {
        guard opener.unit == closer.unit, opener.canOpen else { return false }
        guard closer.unit != NotesUnit.tilde, closer.canOpen || opener.canClose else { return true }
        return closer.length % 3 == 0 || (opener.length + closer.length) % 3 != 0
    }

    private mutating func drop(_ run: Int) {
        let previous = tokens[run].previous, next = tokens[run].next
        if previous >= 0 { tokens[previous].next = next } else { firstRun = next }
        if next >= 0 { tokens[next].previous = previous } else { lastRun = previous }
    }

    // MARK: - What is shown

    private func write(into shown: inout NotesShown, firstSpan: Int) {
        var open = SIMD4<Int32>(repeating: 0)
        var link = -1
        func add(_ source: Range<Int>, code: Bool = false, address: Int = -1) {
            guard !source.isEmpty else { return }
            var style: NotesStyle = code ? .code : []
            if open[Style.bold] > 0 { style.insert(.bold) }
            if open[Style.italic] > 0 { style.insert(.italic) }
            if open[Style.underline] > 0 { style.insert(.underline) }
            if open[Style.strikethrough] > 0 { style.insert(.strikethrough) }
            let at = shown.units.count
            shown.units.append(contentsOf: units[source])
            let index = link >= 0 ? link : address
            shown.add(at..<shown.units.count, style, index >= 0 ? links[index] : nil, after: firstSpan)
        }
        for token in tokens {
            switch token.kind {
            case .text: add(token.source)
            case .code: add(token.source, code: true)
            case .address: add(token.source, address: token.link)
            case .run:
                open &-= token.closes
                add(token.source.lowerBound..<token.source.lowerBound + token.left)
                open &+= token.opens
            case .tag:
                guard token.isPaired else { add(token.source); continue }
                open &-= token.closes
                open &+= token.opens
            case .open:
                if token.isPaired { link = token.link } else { add(token.source) }
            case .close: link = -1
            }
        }
    }
}

// MARK: - Tags and addresses

extension NotesInline {
    /// The tags that are read, by the style they are for. Markdown has no mark for underline; people and programs write `<u>`.
    private static let tagNames: [(name: [UInt16], style: Int)] = [
        ("u", Style.underline), ("ins", Style.underline), ("b", Style.bold), ("strong", Style.bold), ("i", Style.italic),
        ("em", Style.italic), ("s", Style.strikethrough), ("del", Style.strikethrough), ("strike", Style.strikethrough),
    ].map { (Array($0.0.utf16), $0.1) }

    private static func tag(in units: [UInt16], at i: Int, end: Int) -> (style: Int, isClosing: Bool, end: Int)? {
        var from = i + 1
        guard from < end else { return nil }
        let isClosing = units[from] == NotesUnit.slash
        if isClosing { from += 1 }
        for (name, style) in tagNames {
            let close = from + name.count
            guard close < end, units[close] == NotesUnit.greater,
                  zip(name, units[from..<close]).allSatisfy({ $0 == NotesUnit.lowercased($1) }) else { continue }
            return (style, isClosing, close + 1)
        }
        return nil
    }

    /// Whether what begins at `i` reads as a tag or as an address in angle brackets.
    static func isTag(_ units: [UInt16], at i: Int, end: Int) -> Bool {
        tag(in: units, at: i, end: end) != nil || addressInBrackets(in: units, at: i, end: end) != nil
    }

    private static let http = Array("http".utf16)

    /// No address is longer, and a line of nothing but brackets is not searched to its end for each.
    private static let longestAddress = 4096

    private static func addressInBrackets(in units: [UInt16], at i: Int, end: Int) -> Range<Int>? {
        var k = i + 1
        while k < end, k - i <= longestAddress, NotesUnit.lowercased(units[k]) >= 0x61, NotesUnit.lowercased(units[k]) <= 0x7A { k += 1 }
        guard isHTTP(units, i + 1..<k), k + 2 < end, units[k] == NotesUnit.colon, units[k + 1] == NotesUnit.slash,
              units[k + 2] == NotesUnit.slash else { return nil }
        let body = k + 3
        k = body
        while k < end, k - i <= longestAddress, !NotesUnit.isSpace(units[k]), units[k] != NotesUnit.less, units[k] != NotesUnit.greater { k += 1 }
        guard k > body, k < end, units[k] == NotesUnit.greater else { return nil }
        return i + 1..<k
    }

    private static func isHTTP(_ units: [UInt16], _ range: Range<Int>) -> Bool {
        guard range.count == 4 || (range.count == 5 && NotesUnit.lowercased(units[range.upperBound - 1]) == 0x73) else { return false }
        return zip(http, units[range.lowerBound..<range.lowerBound + 4]).allSatisfy { $0 == NotesUnit.lowercased($1) }
    }

    /// The bare address whose colon is at `colon`, beginning no earlier than `from`. The full stop, the bracket or the `**` after it is
    /// not part of it.
    static func bareAddress(in units: [UInt16], at colon: Int, from: Int, end: Int) -> Range<Int>? {
        guard colon + 3 < end, units[colon + 1] == NotesUnit.slash, units[colon + 2] == NotesUnit.slash else { return nil }
        let start: Int
        if colon - 4 >= from, isHTTP(units, colon - 4..<colon) {
            start = colon - 4
        } else if colon - 5 >= from, isHTTP(units, colon - 5..<colon) {
            start = colon - 5
        } else {
            return nil
        }
        if start > 0, start > from, NotesUnit.isWord(units[start - 1]) { return nil }
        var k = colon + 3
        var parentheses = 0
        scan: while k < end {
            var next = k
            // A mark made a letter, as Todoist writes "foo\_bar", counts as the letter; any other backslash ends the address.
            if units[k] == NotesUnit.backslash {
                next += 1
                guard next < end, NotesUnit.isMark(units[next]) else { break }
            }
            let unit = units[next]
            if NotesUnit.isSpace(unit) { break }
            switch unit {
            case NotesUnit.less, NotesUnit.greater, NotesUnit.tick, NotesUnit.closeBracket, 0x22: break scan
            case NotesUnit.openBracket:
                guard let close = closingBracket(in: units, at: next, end: end) else { break scan }
                next = close
            case NotesUnit.openParenthesis: parentheses += 1
            case NotesUnit.closeParenthesis:
                if parentheses == 0 { break scan }
                parentheses -= 1
            default: break
            }
            k = next + 1
        }
        while k > colon + 3, isTrailing(units[k - 1]) {
            k -= 1
            if units[k - 1] == NotesUnit.backslash { k -= 1 }
        }
        return k > colon + 3 ? start..<k : nil
    }

    /// The "]" of the "[" at `i` in a bare address, near it, as "ids[]=4" has one. Nil where the bracket is not the address's own: a link
    /// begins at it, or the "]" ends the words of the link that the address is in, where those of the words are written "\[" and "\]".
    private static func closingBracket(in units: [UInt16], at i: Int, end: Int) -> Int? {
        let isEscaped = units[i - 1] == NotesUnit.backslash
        var depth = 0, k = i, isLetter = isEscaped
        while k < min(end, i + 256) {
            switch units[k] {
            case NotesUnit.backslash:
                guard k + 1 < end, NotesUnit.isMark(units[k + 1]) else { return nil }
                isLetter = true
                k += 1
                continue
            case NotesUnit.openBracket where isLetter == isEscaped: depth += 1
            case NotesUnit.closeBracket where isLetter == isEscaped:
                if !isEscaped, k + 1 < end, units[k + 1] == NotesUnit.openParenthesis, address(in: units, at: k + 2, end: end) != nil { return nil }
                depth -= 1
                if depth == 0 { return k }
            case NotesUnit.openBracket, NotesUnit.closeBracket: if isEscaped { return nil }
            case NotesUnit.less, NotesUnit.greater, NotesUnit.tick, 0x22: return nil
            case let unit: if NotesUnit.isSpace(unit) { return nil }
            }
            isLetter = false
            k += 1
        }
        return nil
    }

    /// The marks and full stops that end a sentence, not an address: . , ; : ! ? ' * _ ~ … ’ ” »
    private static func isTrailing(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x27, NotesUnit.star, NotesUnit.underscore, NotesUnit.tilde, 0x2026, 0x2019, 0x201D, 0xBB: true
        default: false
        }
    }

    /// The address of `[words](address)` or `[words](<address>)` that begins at `i`, and where the link ends. "f[i](x)" is none: an
    /// address has a colon, a slash, a full stop, a # or an @ in it.
    static func address(in units: [UInt16], at i: Int, end: Int) -> (address: String, end: Int)? {
        let limit = min(end, i + longestAddress)
        var k = i, address: [UInt16] = []
        if k < limit, units[k] == NotesUnit.less {
            k += 1
            while k < limit, units[k] != NotesUnit.greater, units[k] != NotesUnit.less { k += 1 }
            guard k + 1 < end, k < limit, units[k] == NotesUnit.greater, units[k + 1] == NotesUnit.closeParenthesis else { return nil }
            address = Array(units[i + 1..<k])
            k += 1
        } else {
            var depth = 0
            while k < limit, units[k] != NotesUnit.closeParenthesis || depth > 0 {
                var unit = units[k]
                if NotesUnit.isSpace(unit) || unit == NotesUnit.less { return nil }
                if unit == NotesUnit.backslash, k + 1 < limit, isPunctuation(units[k + 1]) {
                    k += 1
                    unit = units[k]
                } else if unit == NotesUnit.openParenthesis {
                    depth += 1
                } else if unit == NotesUnit.closeParenthesis {
                    depth -= 1
                }
                address.append(unit)
                k += 1
            }
            guard k < limit else { return nil }
        }
        return isAddress(address) ? (String(decoding: address, as: UTF16.self), k + 1) : nil
    }

    private static func isPunctuation(_ unit: UInt16) -> Bool {
        unit < 0x7F && unit > 0x20 && !NotesUnit.isWord(unit)
    }

    static func isAddress(_ units: [UInt16]) -> Bool {
        units.contains { $0 == NotesUnit.colon || $0 == NotesUnit.slash || $0 == NotesUnit.dot || $0 == NotesUnit.hash || $0 == 0x40 }
    }
}
