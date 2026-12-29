import Foundation

/// Writes a description over what was stored: a line that is as it was keeps its own bytes, and what is written anew is read once before it
/// is kept, so that opening it again shows the same.
struct NotesWriter {
    private let old: NotesReader
    /// The stored text's lines, taken apart as the new ones are.
    private let before: NotesShown
    private let new: NotesShown
    /// For each new line the stored one with the same words, and whether its marker is the same too.
    private var match: [Int?]
    private var isKept: [Bool]
    /// The new lines that begin or end a block of code, or are in one.
    private var blocks: [Int: Int] = [:]
    /// The new lines whose ``` would begin a block when it should not.
    private var looseTicks: Set<Int> = []
    /// The numbered lines of a list in which something changed: their numbers are written out, "1. 1. 1." no longer.
    private var isRenumbered: [Bool]
    /// How this description writes a bullet, what follows a number, and how its lines end.
    private var bullet = NotesUnit.dash
    private var numberMark = NotesUnit.dot
    private var ending = [NotesUnit.newline]

    private var out: [UInt16] = []
    /// What a reader makes of the lines written so far, and the levels as they were shown.
    private var state = NotesListState()
    private var levels = NotesLevels()

    static func markdown(_ notes: NotesText, over original: String) -> String {
        let old = NotesReader(original)
        // Exactly what was read: nobody changed anything.
        if notes.spans == old.shown.spans, notes.text.utf16.elementsEqual(old.shown.units) { return original }
        var writer = NotesWriter(notes, old)
        writer.write()
        return String(decoding: writer.out, as: UTF16.self)
    }

    private init(_ notes: NotesText, _ old: NotesReader) {
        self.old = old
        before = NotesShown(old.shown.notes)
        new = NotesShown(notes)
        match = Array(repeating: nil, count: new.lines.count)
        isKept = Array(repeating: false, count: new.lines.count)
        isRenumbered = Array(repeating: false, count: new.lines.count)
        if let item = old.sources.first(where: { $0.words > $0.range.lowerBound && $0.number == nil }) {
            bullet = old.units[firstUnit(of: item)]
        }
        if let item = old.sources.first(where: { $0.number != nil }) { numberMark = old.units[numberRange(of: item).upperBound] }
        if let line = old.sources.first(where: { !$0.ending.isEmpty }) { ending = Array(old.units[line.ending]) }
        matchLines()
        findBlocks()
        findRenumbered()
    }

    // MARK: - What is as it was

    /// The lines both begin with, the lines both end with, and between them each line with one of the same words.
    private mutating func matchLines() {
        let count = new.lines.count, stored = before.lines.count
        var first = 0
        while first < min(count, stored), isSame(first, first) { keep(first, first); first += 1 }
        var last = 0
        while last < min(count, stored) - first, isSame(count - 1 - last, stored - 1 - last) {
            keep(count - 1 - last, stored - 1 - last)
            last += 1
        }
        guard first < count - last, first < stored - last else { return }
        var places: [ArraySlice<UInt16>: [Int]] = [:]
        for line in (first..<stored - last).reversed() where !before.lines[line].wordRange.isEmpty {
            places[before.units[before.lines[line].wordRange], default: []].append(line)
        }
        for line in first..<count - last {
            let words = new.units[new.lines[line].wordRange]
            guard let place = places[words]?.lastIndex(where: { hasSameWords(line, $0) }),
                  let same = places[words]?.remove(at: place) else { continue }
            if before.lines[same].marker == new.lines[line].marker { keep(line, same) } else { match[line] = same }
        }
    }

    private mutating func keep(_ line: Int, _ stored: Int) {
        match[line] = stored
        isKept[line] = true
    }

    private func isSame(_ line: Int, _ stored: Int) -> Bool {
        new.lines[line].marker == before.lines[stored].marker && hasSameWords(line, stored)
    }

    /// The same letters in the same styles. By their units: to Swift two strings are equal when their accents are only stored differently.
    private func hasSameWords(_ line: Int, _ stored: Int) -> Bool {
        let a = new.lines[line], b = before.lines[stored]
        guard a.wordRange.count == b.wordRange.count, a.spans.count == b.spans.count,
              new.units[a.wordRange].elementsEqual(before.units[b.wordRange]) else { return false }
        let shift = b.words - a.words
        return zip(new.spans[a.spans], before.spans[b.spans]).allSatisfy {
            $0.range.location + shift == $1.range.location && $0.range.length == $1.range.length && $0.style == $1.style && $0.link == $1.link
        }
    }

    // MARK: - Blocks of code

    /// ``` lines go back as they stand when what is between them is nothing but letters; else they are made letters themselves.
    private mutating func findBlocks() {
        var fences: [(line: Int, fence: NotesFence)] = []
        for (index, line) in new.lines.enumerated() where line.marker == nil && writtenSpans(of: line).isEmpty {
            // "\```" in what was stored is ticks and no fence, and stays so.
            if let stored = match[index], isKept[index], !hasPlainBytes(old.sources[stored]) { continue }
            if let fence = NotesFence(new.units, line.range) { fences.append((index, fence)) }
        }
        var i = 0
        // As the reader looks for them (`NotesFence.all`).
        var unended = Int.max
        while i < fences.count {
            let ticks = fences[i].fence.ticks
            guard ticks < unended,
                  let end = fences[(i + 1)...].firstIndex(where: { $0.fence.canClose && $0.fence.ticks >= ticks }) else {
                unended = min(unended, ticks)
                i += 1
                continue
            }
            let from = fences[i].line, to = fences[end].line
            if (from + 1..<to).allSatisfy(isOnlyLetters) {
                blocks[from] = to
                i = end + 1
            } else {
                looseTicks.insert(from)
                i += 1
            }
        }
    }

    private func hasPlainBytes(_ source: NotesReader.Source) -> Bool { !old.units[source.range].contains(NotesUnit.backslash) }

    private func isOnlyLetters(_ line: Int) -> Bool {
        new.lines[line].marker == nil && writtenSpans(of: new.lines[line]).allSatisfy { $0.style == .code && $0.link == nil }
    }

    /// The styles and links of `line` without those of nothing but blanks, which `NotesWords` drops.
    private func writtenSpans(of line: NotesShown.Line) -> [NotesSpan] {
        guard !line.spans.isEmpty else { return [] }
        let first = new.units[line.wordRange].firstIndex { !NotesUnit.isBlank($0) } ?? line.range.upperBound
        return new.spans[line.spans].filter { span in
            guard span.range.upperBound > first else { return false }
            return span.link != nil || span.style.contains(.code) || new.units[Range(span.range)!].contains { !NotesUnit.isSpace($0) }
        }
    }

    // MARK: - Numbers

    /// A list whose items changed is numbered as it is shown; one nobody touched keeps its "1. 1. 1.".
    private mutating func findRenumbered() {
        var runs: [[Int]] = [], open: [Int?] = Array(repeating: nil, count: NotesText.deepestLevel + 1)
        for (index, line) in new.lines.enumerated() {
            if let marker = line.marker {
                for level in open.indices.dropFirst(marker.level + 1) { open[level] = nil }
                guard marker.number != nil else { open[marker.level] = nil; continue }
                if let run = open[marker.level] { runs[run].append(index) } else {
                    open[marker.level] = runs.count
                    runs.append([index])
                }
            } else if line.range.isEmpty || !NotesUnit.isBlank(new.units[line.range.lowerBound]) {
                open = open.map { _ in nil }
            }
        }
        for run in runs where run.contains(where: { !isKept[$0] }) {
            for line in run { isRenumbered[line] = true }
        }
    }

    // MARK: - Writing

    private mutating func write() {
        out.reserveCapacity(new.units.count + 64)
        var index = 0
        while index < new.lines.count {
            if let end = blocks[index] {
                for line in index...end {
                    pass(line)
                    out += new.units[new.lines[line].range]
                    endLine(line)
                }
                index = end + 1
            } else {
                if let marker = new.lines[index].marker { writeItem(index, marker) } else { writePlain(index) }
                endLine(index)
                index += 1
            }
        }
    }

    private mutating func endLine(_ line: Int) {
        guard line < new.lines.count - 1 else { return }
        var end = ending
        if let stored = match[line], !old.sources[stored].ending.isEmpty { end = Array(old.units[old.sources[stored].ending]) }
        // A lone "\r" and the end of a blank line after it would be one end together.
        if out.last == NotesUnit.carriageReturn, end.first == NotesUnit.newline { end = [NotesUnit.carriageReturn] }
        out += end
    }

    /// `line`, which is no item to a reader, is written.
    private mutating func pass(_ line: Int) {
        let shown = NotesBlock(new.units, new.lines[line].range)
        state.pass(shown)
        levels.pass(shown)
    }

    private mutating func writeItem(_ index: Int, _ marker: NotesMarker) {
        let stored = match[index].map { old.sources[$0] }
        let block = isKept[index] ? stored.map { NotesBlock(old.units, $0.range) } : nil
        if let stored, let block, !block.isItem {
            // "1\.\t" is no list's line to a reader, and looks like one.
            pass(index)
            out += old.units[stored.range]
            return
        }
        let shownLevel = marker.level
        var marker = marker
        marker.level = levels.item(shownLevel)
        if let stored, let block {
            // The bytes as they are, if they mean the same under the lines that are above them now.
            var after = state
            if after.item(column: block.column, number: block.number) == marker, stored.number == marker.number || !isRenumbered[index] {
                state = after
                out += old.units[stored.range]
                return
            }
        }
        let level = min(marker.level, state.depth)
        let column = level < state.depth ? state.column(of: level) : columnOfNewLevel(level, shownAs: shownLevel, at: index)
        _ = state.item(column: column, number: marker.number)
        if let stored, stored.column == column {
            out += old.units[stored.range.lowerBound..<stored.range.lowerBound + indentation(of: stored)]
        } else {
            out += [UInt16](repeating: NotesUnit.space, count: column)
        }
        if let number = marker.number {
            out += Array(String(number).utf16)
            out.append(stored.flatMap { $0.number == nil ? nil : old.units[numberRange(of: $0).upperBound] } ?? numberMark)
        } else {
            out.append(stored.flatMap { isBullet($0) ? old.units[firstUnit(of: $0)] : nil } ?? bullet)
        }
        out.append(NotesUnit.space)
        // "- " and "1. " alike: what counts is whether the words after a dash make it a line across the page.
        writeWords(index, stored: stored, after: marker.number == nil ? Array(out.suffix(2)) : Array("1. ".utf16))
    }

    private mutating func writePlain(_ index: Int) {
        let stored = match[index].map { old.sources[$0] }
        pass(index)
        if isKept[index], let stored, !stored.isFenced, !looseTicks.contains(index) {
            out += old.units[stored.range]
        } else {
            writeWords(index, stored: stored, after: [])
        }
    }

    /// Where the first item of a level stands: under the next of its kind if that one stays, else four spaces in, which every reader of
    /// Markdown takes for a level.
    private func columnOfNewLevel(_ level: Int, shownAs shown: Int, at index: Int) -> Int {
        let least = level == 0 ? 0 : state.column(of: level - 1) + 2
        for line in new.lines.indices[(index + 1)...].prefix(40) {
            guard let marker = new.lines[line].marker else {
                if new.lines[line].range.isEmpty { continue }
                break
            }
            if marker.level < shown { break }
            guard marker.level == shown else { continue }
            if isKept[line], let stored = match[line], old.sources[stored].column >= least { return old.sources[stored].column }
            break
        }
        return level == 0 ? 0 : least + 2
    }

    private func firstUnit(of source: NotesReader.Source) -> Int { source.range.lowerBound + indentation(of: source) }

    private func indentation(of source: NotesReader.Source) -> Int { old.units[source.range].prefix(while: NotesUnit.isBlank).count }

    private func isBullet(_ source: NotesReader.Source) -> Bool { source.number == nil && source.words > source.range.lowerBound }

    private func numberRange(of source: NotesReader.Source) -> Range<Int> {
        let first = firstUnit(of: source)
        return first..<first + old.units[first..<source.range.upperBound].prefix(while: NotesUnit.isDigit).count
    }

    // MARK: - Words

    /// The words of a line, after its marker if it has one: as they were stored if they are the same, else in the plainest way that reads
    /// back as they are shown.
    private mutating func writeWords(_ index: Int, stored: NotesReader.Source?, after marker: [UInt16]) {
        let line = new.lines[index]
        let mustNotFence = looseTicks.contains(index)
        /// Whether the line is a list's when it should be, and no other.
        func isRight(_ units: [UInt16]) -> Bool {
            let whole = marker + units
            let block = NotesBlock(whole, 0..<whole.count)
            guard marker.isEmpty else { return block.isItem && block.words == marker.count }
            return !block.isItem && !(mustNotFence && NotesFence(whole, 0..<whole.count) != nil)
        }
        if let stored, !stored.isFenced {
            let units = Array(old.units[stored.words..<stored.range.upperBound])
            if isRight(units) { out += units; return }
        }
        let words = NotesWords(new.units[line.wordRange], new.spans[line.spans], from: line.words, after: marker)
        for way in NotesWords.Way.all {
            let units = words.written(way)
            if way.isLast || (isRight(units) && words.reads(units)) { out += units; return }
        }
    }
}

/// One line's words on their way into Markdown.
struct NotesWords {
    /// How a line is written: the first way that reads back right is taken.
    struct Way {
        /// Letters that would be read as marks get a backslash.
        var escapes = true
        /// An address stands as it is, without `[…](…)`.
        var hasBareAddresses = false
        /// `<b>` for `**`: tags do not mind where a word begins.
        var hasTags = false
        /// The letters alone.
        var isLast = false

        static let all = [Way(escapes: false, hasBareAddresses: true), Way(hasBareAddresses: true), Way(), Way(hasTags: true), Way(isLast: true)]
    }

    private let units: [UInt16]
    /// The marker they follow, if they are a list's.
    private let marker: [UInt16]
    /// For each unit its style, and which of `links` it belongs to; -1 for none.
    private var styles: [NotesStyle]
    private var link: [Int]
    private var links: [String] = []

    private static let marked: [NotesStyle] = [.bold, .italic, .underline, .strikethrough]

    init(_ words: ArraySlice<UInt16>, _ spans: ArraySlice<NotesSpan>, from start: Int, after marker: [UInt16]) {
        // Markdown knows no blank at the start of an item.
        let skipped = marker.isEmpty ? 0 : words.prefix(while: NotesUnit.isBlank).count
        units = Array(words.dropFirst(skipped))
        self.marker = marker
        styles = Array(repeating: [], count: units.count)
        link = Array(repeating: -1, count: units.count)
        for span in spans {
            let range = max(0, span.range.lowerBound - start - skipped)..<max(0, span.range.upperBound - start - skipped)
            for i in range { styles[i] = span.style }
            guard let address = span.link.flatMap(Self.writable), !range.isEmpty else { continue }
            if links.last != address { links.append(address) }
            for i in range { link[i] = links.count - 1 }
        }
        // Half an emoji has no style of its own.
        for i in units.indices.dropFirst() where UTF16.isTrailSurrogate(units[i]) {
            styles[i] = styles[i - 1]
            link[i] = link[i - 1]
        }
        // What sets a line in is not styled: "`  code`" would stand at the margin and end the list above it.
        for i in 0..<units.prefix(while: NotesUnit.isBlank).count {
            styles[i] = []
            link[i] = -1
        }
        for style in Self.marked { trim(style) }
    }

    /// An address as it can stand in a line; nil for what is none.
    private static func writable(_ address: String) -> String? {
        var units: [UInt16] = []
        for unit in address.utf16 {
            switch unit {
            case NotesUnit.less: units += Array("%3C".utf16)
            case NotesUnit.greater: units += Array("%3E".utf16)
            default: if !NotesUnit.isLineEnd(unit) { units.append(unit) }
            }
        }
        return NotesInline.isAddress(units) ? String(decoding: units, as: UTF16.self) : nil
    }

    /// Spaces at the ends of what is bold stay outside its marks: "**word** " is bold, "**word **" is stars.
    private mutating func trim(_ style: NotesStyle) {
        var i = 0
        while i < units.count {
            guard styles[i].contains(style) else { i += 1; continue }
            var end = i, first = -1, last = -1
            while end < units.count, styles[end].contains(style) {
                if !NotesUnit.isSpace(units[end]) {
                    if first < 0 { first = end }
                    last = end
                }
                end += 1
            }
            for k in i..<end where first < 0 || k < first || k > last { styles[k].remove(style) }
            i = end
        }
    }

    // MARK: - Reading back

    /// Whether `markdown` shows these words so. An address that nobody made a link is one when it is read.
    func reads(_ markdown: [UInt16]) -> Bool {
        var shown = NotesShown()
        let start = marker.isEmpty ? markdown.prefix(while: NotesUnit.isBlank).count : 0
        NotesInline.read(markdown, 0..<markdown.count, start: start, into: &shown, firstSpan: 0)
        guard shown.units == units else { return false }
        var at = 0
        for span in shown.spans {
            for i in at..<span.range.lowerBound where !styles[i].isEmpty || link[i] >= 0 { return false }
            at = span.range.lowerBound
            while at < span.range.upperBound {
                let from = at
                while at < span.range.upperBound, link[at] == link[from] {
                    guard styles[at] == span.style else { return false }
                    at += 1
                }
                if link[from] >= 0 {
                    guard links[link[from]] == span.link else { return false }
                } else if let address = span.link {
                    guard address.utf16.elementsEqual(units[from..<at]) else { return false }
                }
            }
        }
        for i in at..<units.count where !styles[i].isEmpty || link[i] >= 0 { return false }
        return true
    }

    // MARK: - Writing

    /// Whether the words begin as a list's line does and are none's, or make of one a line across the page: "- ---".
    private var misleads: Bool {
        // With a letter more "* * *" is an item too: a mark further on is one.
        let whole = marker.isEmpty ? units + [0x78] : marker + units
        return NotesBlock(whole, 0..<whole.count).isItem == marker.isEmpty
    }

    func written(_ way: Way) -> [UInt16] {
        var out = Output(units: units, way: way, misleads: misleads)
        guard !way.isLast else {
            out.add(0..<units.count, inLink: false, isEdge: (true, true))
            return out.units
        }
        // What is open, the one that ends last first; a link is the one without a style.
        var open: [(style: NotesStyle?, end: Int)] = []
        var openLink = -1
        var i = 0
        while i < units.count {
            let style = styles[i].subtracting(.code), isCode = styles[i].contains(.code), linked = isBare(at: i, way) ? -1 : link[i]
            var end = i + 1
            while end < units.count, styles[end] == styles[i], link[end] == link[i] { end += 1 }

            func close(downTo count: Int) {
                while open.count > count {
                    let last = open.removeLast()
                    if let style = last.style { out.mark(style, closes: true) } else { out.closeLink(links[openLink]); openLink = -1 }
                }
            }
            if let ended = open.firstIndex(where: { $0.style.map { !style.contains($0) } ?? (openLink != linked) }) { close(downTo: ended) }
            if linked >= 0, openLink < 0 {
                let linkEnd = self.end(from: i) { link[$0] == linked }
                // Marks and brackets nest: what ends inside the link begins again in it.
                if let short = open.firstIndex(where: { $0.end < linkEnd }) { close(downTo: short) }
                out.openLink()
                openLink = linked
                open.append((nil, linkEnd))
            }
            let missing = Self.marked.filter { style.contains($0) && !open.map(\.style).contains($0) }
                .map { style in (style: style, end: self.end(from: i) { styles[$0].contains(style) }) }
                .sorted { $0.end > $1.end }
            for one in missing {
                out.mark(one.style, closes: false)
                open.append((one.style, one.end))
            }
            if isCode { out.code(i..<end) } else {
                out.add(i..<end, inLink: openLink >= 0, isEdge: (i > 0 && !isBare(at: i, way), end < units.count))
            }
            i = end
            if i == units.count { close(downTo: 0) }
        }
        return out.units
    }

    private func end(from start: Int, while holds: (Int) -> Bool) -> Int {
        var end = start + 1
        while end < units.count, holds(end) { end += 1 }
        return end
    }

    /// Whether the link at `i` is an address that stands for itself, so it needs no brackets.
    private func isBare(at i: Int, _ way: Way) -> Bool {
        guard way.hasBareAddresses, link[i] >= 0 else { return false }
        var from = i
        while from > 0, link[from - 1] == link[i] { from -= 1 }
        return links[link[i]].utf16.elementsEqual(units[from..<end(from: i) { link[$0] == link[i] }])
    }

    /// The line as it grows.
    private struct Output {
        let words: [UInt16]
        let way: Way
        var units: [UInt16] = []
        /// The backslashes of the words that stand last: before a mark each of them is written twice.
        private var backslashes = 0
        /// Where the words begin that are not blank; past the line's end once a mark stands before them, for then they begin it no more.
        private var start: Int
        /// As `NotesWords.misleads`: the first mark is a letter.
        private let misleads: Bool

        init(units: [UInt16], way: Way, misleads: Bool) {
            words = units
            self.way = way
            self.misleads = misleads
            start = units.prefix(while: NotesUnit.isBlank).count
        }

        private mutating func beginMark() {
            if way.escapes { units += [UInt16](repeating: NotesUnit.backslash, count: backslashes) }
            backslashes = 0
            start = words.count
        }

        mutating func mark(_ style: NotesStyle, closes: Bool) {
            beginMark()
            switch style {
            case .bold: units += Array((way.hasTags ? closes ? "</b>" : "<b>" : "**").utf16)
            case .italic: units += Array((way.hasTags ? closes ? "</i>" : "<i>" : "*").utf16)
            case .strikethrough: units += Array((way.hasTags ? closes ? "</s>" : "<s>" : "~~").utf16)
            default: units += Array((closes ? "</u>" : "<u>").utf16)
            }
        }

        mutating func openLink() {
            beginMark()
            units.append(NotesUnit.openBracket)
        }

        mutating func closeLink(_ address: String) {
            beginMark()
            var depth = 0, isPlain = true
            for unit in address.utf16 {
                if unit == NotesUnit.openParenthesis { depth += 1 }
                if unit == NotesUnit.closeParenthesis { depth -= 1 }
                if depth < 0 || NotesUnit.isSpace(unit) || unit == NotesUnit.backslash { isPlain = false }
            }
            units += Array((isPlain && depth == 0 ? "](\(address))" : "](<\(address)>)").utf16)
        }

        /// Code between more ticks than it has in a row.
        mutating func code(_ range: Range<Int>) {
            beginMark()
            var longest = 0, run = 0
            for unit in words[range] {
                run = unit == NotesUnit.tick ? run + 1 : 0
                longest = max(longest, run)
            }
            let ticks = [UInt16](repeating: NotesUnit.tick, count: longest + 1)
            let first = words[range.lowerBound], last = words[range.upperBound - 1]
            let isPadded = first == NotesUnit.tick || last == NotesUnit.tick
                || (first == NotesUnit.space && last == NotesUnit.space && words[range].contains { $0 != NotesUnit.space })
            units += ticks
            if isPadded { units.append(NotesUnit.space) }
            units += words[range]
            if isPadded { units.append(NotesUnit.space) }
            units += ticks
        }

        /// Letters. At an edge where a mark stands beside them, what is beside a letter is not known from the words alone.
        mutating func add(_ range: Range<Int>, inLink: Bool, isEdge: (first: Bool, last: Bool)) {
            guard way.escapes else { units += words[range]; return }
            for i in range {
                let unit = words[i]
                if unit == NotesUnit.backslash {
                    units.append(unit)
                    backslashes += 1
                    continue
                }
                let isBeforeMark = isEdge.last && i == range.upperBound - 1
                var couldBeEscaped = NotesInline.isEscapable(words, at: i, backslashesFrom: i - backslashes, start: start, end: words.count)
                    || (backslashes == 0 && isMarkerEnd(i))
                // "1." is a number only where a blank follows.
                if isBeforeMark, unit == NotesUnit.dot || unit == NotesUnit.closeParenthesis { couldBeEscaped = false }
                if couldBeEscaped, backslashes > 0 || needsEscape(i, inLink, isBeforeMark || (isEdge.first && i == range.lowerBound)) {
                    units += [UInt16](repeating: NotesUnit.backslash, count: backslashes + 1)
                }
                backslashes = 0
                units.append(unit)
            }
        }

        /// The full stop of a "1. " that is no list's.
        private func isMarkerEnd(_ i: Int) -> Bool {
            misleads && i > start && (words[i] == NotesUnit.dot || words[i] == NotesUnit.closeParenthesis)
                && words[start..<i].allSatisfy(NotesUnit.isDigit)
        }

        private func needsEscape(_ i: Int, _ inLink: Bool, _ isAtEdge: Bool) -> Bool {
            if way.isLast { return NotesUnit.isMark(words[i]) || (misleads && (i == start || isMarkerEnd(i))) }
            let before = i > 0 ? words[i - 1] : NotesUnit.space, after = i + 1 < words.count ? words[i + 1] : NotesUnit.space
            switch words[i] {
            case NotesUnit.star:
                if misleads, i == start { return true }
                return isAtEdge || !(NotesUnit.isSpace(before) && NotesUnit.isSpace(after)) && !(NotesUnit.isDigit(before) && NotesUnit.isDigit(after))
            case NotesUnit.underscore: return isAtEdge || !(NotesUnit.isWord(before) && NotesUnit.isWord(after))
            case NotesUnit.tilde: return isAtEdge || before == NotesUnit.tilde || after == NotesUnit.tilde
            case NotesUnit.tick: return true
            case NotesUnit.openBracket: return inLink
            case NotesUnit.closeBracket: return inLink || after == NotesUnit.openParenthesis
            case NotesUnit.less: return NotesInline.isTag(words, at: i, end: words.count)
            default: return misleads && (i == start || isMarkerEnd(i))
            }
        }
    }
}
