import Foundation

/// The one line a place is in, found without taking the whole text apart: every key and every move of the caret asks for it.
struct NotesLineAt {
    /// Where it begins in the text, and its units without their ending.
    let start: Int
    let units: [UInt16]
    private(set) var marker: NotesMarker?
    /// Where its words begin in the text.
    private(set) var wordsStart: Int

    var end: Int { start + units.count }

    init?(_ notes: NotesText, _ location: Int) {
        let all = notes.text.utf16
        guard location >= 0, let at = all.index(all.startIndex, offsetBy: location, limitedBy: all.endIndex) else { return nil }
        var before: [UInt16] = []
        var i = at
        while i > all.startIndex {
            i = all.index(before: i)
            if NotesUnit.isLineEnd(all[i]) { break }
            before.append(all[i])
        }
        start = location - before.count
        units = Array(before.reversed()) + all[at...].prefix { !NotesUnit.isLineEnd($0) }
        wordsStart = start
        guard let found = NotesMarker.shown(in: units, 0..<units.count) else { return }
        let line = start..<start + units.count
        guard !notes.spans.contains(where: { $0.isCode(over: line) }) else { return }
        marker = found.marker
        wordsStart = start + found.words
    }

    /// Whether the first item under `location` is under another one, so that it matters whether the list still goes on above it.
    static func isNestedItemNext(_ notes: NotesText, after location: Int) -> Bool {
        var rest = notes.text.utf16.dropFirst(location)
        while let end = rest.firstIndex(where: NotesUnit.isLineEnd) {
            rest = rest[rest.index(after: end)...]
            // A marker is no longer than this.
            let start = Array(rest.prefix(NotesText.deepestLevel + 5).prefix { !NotesUnit.isLineEnd($0) })
            if let found = NotesMarker.shown(in: start, 0..<start.count) { return found.marker.level > 0 }
        }
        return false
    }
}

/// A line as it is worked on.
struct NotesDraftLine {
    /// Where a numbered line gets its number from.
    enum Number {
        /// Its own.
        case own
        /// One more than the item before it on its level, as it was; 1 when there is none now.
        case follows
        /// As `follows`, for a line that comes new into a list.
        case next
        /// As `next`, but a list that ended with a blank line is not gone on with.
        case start
    }

    var marker: NotesMarker?
    var number = Number.own
    /// Its words, with a style and a link for each unit.
    var units: [UInt16] = []
    var styles: [NotesStyle] = []
    var links: [String?] = []
    /// Where the caret is, when lines are joined.
    var offset = 0

    var isEmpty: Bool { units.isEmpty }
    var isBlank: Bool { units.allSatisfy(NotesUnit.isBlank) }

    func part(_ range: Range<Int>) -> NotesDraftLine {
        NotesDraftLine(marker: marker, number: number, units: Array(units[range]), styles: Array(styles[range]), links: Array(links[range]))
    }

    /// Without the blanks at its start, which an item has none of.
    func trimmed() -> NotesDraftLine { part(units.prefix(while: NotesUnit.isBlank).count..<units.count) }

    /// The words of `other` after its own.
    func joined(with other: NotesDraftLine) -> NotesDraftLine {
        NotesDraftLine(marker: marker, number: number, units: units + other.units, styles: styles + other.styles, links: links + other.links)
    }
}

extension NotesLevels {
    mutating func pass(_ line: NotesDraftLine) {
        if let marker = line.marker { _ = item(marker.level) } else { pass(NotesBlock(line.units, 0..<line.units.count)) }
    }
}

/// A description taken apart to be changed, and put together again as one edit.
struct NotesDraft {
    let shown: NotesShown
    /// As they are shown, also where an item has lost the one it was under: `edit` puts that right.
    private(set) var lines: [NotesDraftLine] = []

    init(_ notes: NotesText) {
        shown = NotesShown(notes)
        lines.reserveCapacity(shown.lines.count)
        var state = NumberState()
        for line in shown.lines {
            var draft = NotesDraftLine(marker: line.marker, units: Array(shown.units[line.wordRange]))
            draft.styles = Array(repeating: [], count: draft.units.count)
            draft.links = Array(repeating: nil, count: draft.units.count)
            for span in shown.spans[line.spans] {
                for i in span.range.lowerBound - line.words..<span.range.upperBound - line.words {
                    draft.styles[i] = span.style
                    draft.links[i] = span.link
                }
            }
            var placed = draft
            state.pass(&placed, counts: false)
            draft.number = placed.number
            lines.append(draft)
        }
    }

    // MARK: - Places

    func line(at location: Int) -> Int { shown.line(at: location) }

    func start(of line: Int) -> Int { shown.lines[line].range.lowerBound }

    /// The first and the last line of `selection`. A selection that ends where a line begins does not hold that line.
    func lines(of selection: NSRange) -> (first: Int, last: Int) {
        let first = self.line(at: selection.location)
        var last = self.line(at: selection.upperBound)
        if last > first, selection.upperBound == self.start(of: last) { last -= 1 }
        return (first, last)
    }

    /// The lines both ends of `range` are in, which are one when it is gone.
    func touched(by range: NSRange) -> (first: Int, last: Int) { (line(at: range.location), line(at: range.upperBound)) }

    /// Which words of `line` are in `selection`.
    func words(of line: Int, in selection: NSRange) -> Range<Int> {
        let words = shown.lines[line].wordRange
        let from = min(max(selection.location, words.lowerBound), words.upperBound)
        return from - words.lowerBound..<min(max(selection.upperBound, from), words.upperBound) - words.lowerBound
    }

    /// What is left of the lines of `range` without it, as one line with the first one's marker; its `offset` is where they meet.
    func joined(_ range: NSRange) -> NotesDraftLine {
        let first = self.line(at: range.location), last = self.line(at: range.upperBound)
        let left = lines[first].part(0..<words(of: first, in: range).lowerBound)
        var line = left.joined(with: lines[last].part(words(of: last, in: range).upperBound..<lines[last].units.count))
        line.offset = left.units.count
        return line
    }

    /// Whether `line` is in a block between two ``` lines, or after one that is not ended yet: there "- " is no list.
    func isInCode(_ line: Int) -> Bool {
        var open: Int?
        for index in 0..<line where lines[index].marker == nil && lines[index].units.first(where: { !NotesUnit.isBlank($0) }) == NotesUnit.tick {
            guard let fence = NotesFence(lines[index].units, 0..<lines[index].units.count) else { continue }
            if let ticks = open { if fence.canClose, fence.ticks >= ticks { open = nil } } else { open = fence.ticks }
        }
        return open != nil
    }

    // MARK: - Lists

    /// The items of `chosen` one level in or out, each with the items under it.
    ///
    /// With `leavesList` an item of the first level becomes a plain line; without it such a one stays.
    func moved(_ chosen: ClosedRange<Int>, outward: Bool, leavesList: Bool = false, _ selection: NSRange) -> NotesEdit {
        let still = NotesEdit(range: NSRange(location: selection.location, length: 0), replacement: NotesText(), selection: selection)
        guard let first = chosen.first(where: { lines[$0].marker != nil }), let level = lines[first].marker?.level else { return still }
        if !outward {
            var levels = levels(above: first)
            let depth = levels.depth
            guard levels.item(level) < min(depth, NotesText.deepestLevel) else { return still }
        } else if !leavesList, chosen.allSatisfy({ lines[$0].marker?.level ?? 0 == 0 }) {
            return still
        }
        var changed: [NotesDraftLine] = [], root: Int?, levels = levels(above: chosen.lowerBound)
        var index = chosen.lowerBound
        while index < lines.count {
            var line = lines[index]
            let isChosen = chosen.contains(index)
            levels.pass(line)
            if let marker = line.marker {
                guard isChosen || (root.map { marker.level > $0 } ?? false) else { break }
                let stays = outward && marker.level == 0 && !leavesList
                if isChosen, !stays { root = min(root ?? marker.level, marker.level) }
                if outward, marker.level == 0 {
                    if !stays { line.marker = nil }
                } else {
                    line.marker!.level = min(marker.level + (outward ? -1 : 1), NotesText.deepestLevel)
                    if isChosen { line.number = .next }
                }
            } else if !isChosen, levels.depth == 0 {
                break
            }
            changed.append(line)
            index += 1
        }
        return edit(chosen.lowerBound...(index - 1), changed, selection)
    }

    private func levels(above line: Int) -> NotesLevels {
        lines[..<line].reduce(into: NotesLevels()) { $0.pass($1) }
    }

    /// What the numbers and levels of a line depend on.
    private struct NumberState {
        private var levels = NotesLevels()
        /// The last number on each level, and whether nothing has come between since.
        private var numbers = [Int?](repeating: nil, count: NotesText.deepestLevel + 1)
        private var isUnbroken = [Bool](repeating: false, count: NotesText.deepestLevel + 1)

        /// Gives the next line the level it stands on, and with `counts` its number; without, it is noted whether the number it has goes on
        /// from the one before.
        mutating func pass(_ line: inout NotesDraftLine, counts: Bool) {
            guard var marker = line.marker else {
                levels.pass(line)
                // The first level may go on after a paragraph: "1.", a few words, "2.".
                if levels.depth == 0 { for level in numbers.indices.dropFirst() { numbers[level] = nil } }
                if line.units.first.map({ !NotesUnit.isBlank($0) }) ?? true { isUnbroken = isUnbroken.map { _ in false } }
                return
            }
            let depth = levels.depth
            marker.level = levels.item(marker.level)
            // A bullet between two numbers does not end the counting.
            if let own = marker.number {
                let last = numbers[marker.level], next = (last ?? 0) + 1
                if counts {
                    let number = switch line.number {
                    // Two of one number in a row are counted through when they are read.
                    case .own: isUnbroken[marker.level] && last == own ? next : own
                    case .follows: next
                    case .next: depth > marker.level ? next : 1
                    case .start: isUnbroken[marker.level] ? next : 1
                    }
                    marker.number = min(number, NotesMarker.highestNumber)
                } else if last != nil, own == next {
                    line.number = .follows
                }
                numbers[marker.level] = marker.number
            }
            isUnbroken[marker.level] = marker.number != nil
            for deeper in numbers.indices.dropFirst(marker.level + 1) {
                numbers[deeper] = nil
                isUnbroken[deeper] = false
            }
            line.marker = marker
        }
    }

    // MARK: - One edit

    /// The edit that puts `new` in the place of the lines `old`, with the levels and numbers from there on made right; the selection
    /// stays on the words it is on.
    func edit(_ old: ClosedRange<Int>, _ new: [NotesDraftLine], _ selection: NSRange) -> NotesEdit {
        func place(_ location: Int) -> (Int, Int) {
            let line = min(max(self.line(at: location), old.lowerBound), old.upperBound)
            // Blanks that went from the start of the words.
            let gone = max(0, lines[line].units.count - new[line - old.lowerBound].units.count)
            let offset = location - shown.lines[line].words - gone
            return (line - old.lowerBound, min(max(0, offset), new[line - old.lowerBound].units.count))
        }
        return edit(old, new, from: place(selection.location), to: place(selection.upperBound))
    }

    func edit(_ old: ClosedRange<Int>, _ new: [NotesDraftLine], caret: (Int, Int)) -> NotesEdit { edit(old, new, from: caret, to: caret) }

    private func edit(_ old: ClosedRange<Int>, _ new: [NotesDraftLine], from: (line: Int, offset: Int), to: (line: Int, offset: Int)) -> NotesEdit {
        var state = NumberState()
        for var line in lines[..<old.lowerBound] { state.pass(&line, counts: false) }
        var written: [NotesDraftLine] = []
        /// How many of `written` there must be: the rest is as it was.
        var needed = new.count
        let rest = lines[(old.upperBound + 1)...]
        for (index, line) in (new + rest).enumerated() {
            var line = line
            state.pass(&line, counts: true)
            if index >= new.count, shown.lines[old.upperBound + 1 + index - new.count].marker != line.marker { needed = index + 1 }
            written.append(line)
        }
        written.removeSubrange(needed...)

        var after = NotesShown(), places: [Int] = []
        for line in written {
            if !places.isEmpty { after.units.append(NotesUnit.newline) }
            let first = after.spans.count
            after.units += line.marker?.units ?? []
            let start = after.units.count
            places.append(start)
            after.units += line.units
            for i in line.units.indices { after.add(start + i..<start + i + 1, line.styles[i], line.links[i], after: first) }
        }
        let range = self.start(of: old.lowerBound)..<shown.lines[old.upperBound + needed - new.count].range.upperBound
        let start = places[from.line] + from.offset, end = places[to.line] + to.offset
        return Self.smallest(NotesEdit(range: NSRange(range), replacement: after.notes,
                                       selection: NSRange(location: range.lowerBound + start, length: max(0, end - start))), of: shown)
    }

    /// The same edit without what stays as it is at both its ends: a text view then lays out no more than it must, and Undo marks no more.
    static func smallest(_ edit: NotesEdit, of shown: NotesShown) -> NotesEdit {
        let before = shown.units[Range(edit.range)!], after = Array(edit.replacement.text.utf16)
        let shift = edit.range.location
        let old = shown.spans.filter { $0.range.upperBound > edit.range.location && $0.range.location < edit.range.upperBound }
            .map { NotesSpan(range: NSRange(location: $0.range.location - shift, length: $0.range.length), style: $0.style, link: $0.link) }
        let new = edit.replacement.spans
        let least = min(before.count, after.count)
        var head = zip(before, after).prefix { $0 == $1 }.count
        // Where the first style differs.
        for index in 0..<max(old.count, new.count) {
            guard index < old.count, index < new.count else {
                head = min(head, (index < old.count ? old[index] : new[index]).range.location)
                break
            }
            guard old[index] != new[index] else { continue }
            let isLonger = old[index].range.location == new[index].range.location && old[index].style == new[index].style && old[index].link == new[index].link
            head = min(head, isLonger ? min(old[index].range.upperBound, new[index].range.upperBound)
                       : min(old[index].range.location, new[index].range.location))
            break
        }
        var tail = min(zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count, least - head)
        for index in 1...max(old.count, new.count, 1) {
            // The same from the end, in places counted from there.
            func ends(_ spans: [NotesSpan], _ count: Int) -> (from: Int, to: Int, span: NotesSpan)? {
                guard index <= spans.count else { return nil }
                let span = spans[spans.count - index]
                return (count - span.range.upperBound, count - span.range.location, span)
            }
            let a = ends(old, before.count), b = ends(new, after.count)
            guard let a, let b else {
                if let one = a ?? b { tail = min(tail, max(0, one.from)) }
                break
            }
            if a.from == b.from, a.to == b.to, a.span.style == b.span.style, a.span.link == b.span.link { continue }
            let isLonger = a.from == b.from && a.span.style == b.span.style && a.span.link == b.span.link
            tail = min(tail, max(0, isLonger ? min(a.to, b.to) : min(a.from, b.from)))
            break
        }
        // Never between the halves of one character.
        while head > 0, head < after.count, UTF16.isTrailSurrogate(after[head])
                || (head < before.count && UTF16.isTrailSurrogate(before[before.startIndex + head])) { head -= 1 }
        while tail > 0, UTF16.isTrailSurrogate(after[after.count - tail]) || UTF16.isTrailSurrogate(before[before.endIndex - tail]) { tail -= 1 }

        var out = edit
        out.range = NSRange(location: shift + head, length: before.count - head - tail)
        out.replacement = NotesText(text: String(decoding: after[head..<after.count - tail], as: UTF16.self), spans: new.compactMap { span in
            let from = max(span.range.location, head), to = min(span.range.upperBound, after.count - tail)
            return from < to ? NotesSpan(range: NSRange(location: from - head, length: to - from), style: span.style, link: span.link) : nil
        })
        return out
    }
}
