import Foundation
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Draws the ground of code as a small plate with round corners, a little wider than its letters, and everything else as ever.
private final class NotesLayoutManager: NSLayoutManager {
    /// Letters changed, whoever changed them. Heard here and not as the storage's delegate, which on iOS a text view keeps for itself.
    var onLetters: () -> Void = {}

    override func processEditing(for storage: NSTextStorage, edited actions: HighlightEditActions, range: NSRange, changeInLength: Int,
                                 invalidatedRange: NSRange) {
        // First: the text view moves its selection in here, and says so.
        if actions.contains(.editedCharacters) { onLetters() }
        super.processEditing(for: storage, edited: actions, range: range, changeInLength: changeInLength, invalidatedRange: invalidatedRange)
    }

    override func fillBackgroundRectArray(_ rects: UnsafePointer<CGRect>, count: Int, forCharacterRange range: NSRange, color: HighlightPlatformColor) {
        // The selection is filled by the same call.
        guard textStorage?.attribute(.backgroundColor, at: range.location, effectiveRange: nil) as? HighlightPlatformColor == color else {
            return super.fillBackgroundRectArray(rects, count: count, forCharacterRange: range, color: color)
        }
        for index in 0..<count {
            let plate = rects[index].insetBy(dx: -1.5, dy: 0.5)
            #if os(iOS)
            UIBezierPath(roundedRect: plate, cornerRadius: 4).fill()
            #else
            NSBezierPath(roundedRect: plate, xRadius: 4, yRadius: 4).fill()
            #endif
        }
    }
}

/// The TextKit 1 stack a description is written in on both platforms (the title's kind, `HighlightTextStack`), and what turns
/// `NotesText` into letters with a look and back (round 44, brief 232).
///
/// Each letter keeps its style and link under two keys of our own (`NotesLook.styleKey`, `linkKey`); fonts, underlines and indents are
/// made from those and from the line it stands in (`restyle`), so nothing the keyboard, a paste or AppKit's own menus put on a letter
/// ever reaches what is stored.
@MainActor
final class NotesTextStack {
    let storage = NSTextStorage()
    var layoutManager: NSLayoutManager { layout }
    private let layout = NotesLayoutManager()
    private var measure: (NSLayoutManager, NSTextContainer)?
    let container: NSTextContainer

    /// Runs `body` whenever letters change, before the text view says so.
    func onLetters(_ body: @escaping () -> Void) { layout.onLetters = body }

    init() {
        container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
    }

    private var text: NSString { storage.mutableString }

    // MARK: Lines

    /// One line of the shown text with its end; a list's has a level.
    struct Line: Equatable {
        var range: NSRange
        /// After the marker, before the line's end.
        var words: NSRange
        var level: Int?
        /// Of a numbered item's number; 0 for a bullet.
        var digits = 0

        var end: Int { NSMaxRange(range) }
        var hasEnd: Bool { NSMaxRange(words) < end }
    }

    private static let tab: unichar = 0x09, bullet: unichar = 0x2022, stop: unichar = 0x2E

    /// The line `location` is in. A marker is what `NotesText` says it is: tabs for the level, then "•" or a number with its stop, then
    /// a tab. In a block of code the same letters are letters.
    func line(at location: Int) -> Line {
        let text = text
        var start = 0, end = 0, contentsEnd = 0
        text.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(location, text.length), length: 0))
        let range = NSRange(location: start, length: end - start)
        let plain = Line(range: range, words: NSRange(location: start, length: contentsEnd - start))
        var at = start, level = 0, digits = 0
        while at < contentsEnd, text.character(at: at) == Self.tab { at += 1; level += 1 }
        guard at < contentsEnd else { return plain }
        if text.character(at: at) == Self.bullet {
            at += 1
        } else {
            while at < contentsEnd, digits < 4, (0x30...0x39).contains(text.character(at: at)) { at += 1; digits += 1 }
            guard (1...3).contains(digits), at < contentsEnd, text.character(at: at) == Self.stop else { return plain }
            at += 1
        }
        guard at < contentsEnd, text.character(at: at) == Self.tab,
              !NotesStyle(rawValue: storage.attribute(NotesLook.styleKey, at: start, effectiveRange: nil) as? Int ?? 0).contains(.code)
        else { return plain }
        return Line(range: range, words: NSRange(location: at + 1, length: contentsEnd - at - 1), level: min(level, NotesText.deepestLevel),
                    digits: digits)
    }

    private func lineAbove(_ line: Line) -> Line? { line.range.location > 0 ? self.line(at: line.range.location - 1) : nil }
    /// The empty line after a last line's end is one too.
    private func lineBelow(_ line: Line) -> Line? { line.hasEnd ? self.line(at: line.end) : nil }

    /// The lines `range` touches.
    func lines(in range: NSRange) -> [Line] {
        var lines = [line(at: range.location)]
        while let below = lineBelow(lines[lines.count - 1]), below.range.location < NSMaxRange(range) { lines.append(below) }
        return lines
    }

    // MARK: Reading

    /// What the text view holds, as the words and their styles.
    func read() -> NotesText {
        var words = storage.string
        words.makeContiguousUTF8()
        var spans: [NotesSpan] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            let style = NotesStyle(rawValue: attributes[NotesLook.styleKey] as? Int ?? 0), link = attributes[NotesLook.linkKey] as? String
            guard !style.isEmpty || link != nil else { return }
            if let last = spans.last, last.style == style, last.link == link, NSMaxRange(last.range) == range.location {
                spans[spans.count - 1].range.length += range.length
            } else {
                spans.append(NotesSpan(range: range, style: style, link: link))
            }
        }
        return NotesText(text: words, spans: spans)
    }

    // MARK: Writing

    /// Puts `notes` in the place of `range`, with the look still to come (`restyle`).
    func replace(_ range: NSRange, with notes: NotesText) {
        let letters = NSMutableAttributedString(string: notes.text, attributes: [NotesLook.styleKey: 0])
        let whole = NSRange(location: 0, length: letters.length)
        for span in notes.spans {
            let range = NSIntersectionRange(span.range, whole)
            letters.addAttribute(NotesLook.styleKey, value: span.style.rawValue, range: range)
            if let link = span.link { letters.addAttribute(NotesLook.linkKey, value: link, range: range) }
        }
        storage.replaceCharacters(in: range, with: letters)
    }

    /// Gives the letters of `range` a style and a link, their look still to come.
    func give(_ style: NotesStyle, link: String?, to range: NSRange) {
        storage.addAttribute(NotesLook.styleKey, value: style.rawValue, range: range)
        if let link {
            storage.addAttribute(NotesLook.linkKey, value: link, range: range)
        } else {
            storage.removeAttribute(NotesLook.linkKey, range: range)
        }
    }

    /// The look of the lines `edited` touches, made from their letters' styles, and the indents of the list they are in: its numbers may
    /// have become wider, and the lines beside a list keep off it. `unknown`: the style of letters that carry none (an input method's,
    /// a drop's). Only what differs is written, so a letter typed in the middle of a word changes nothing here.
    func restyle(_ edited: NSRange, look: NotesLook, unknown: NotesStyle = []) {
        let touched = lines(in: edited)
        var above: [Line] = []
        var top = touched[0]
        while let line = lineAbove(top) {
            above.append(line)
            top = line
            if line.level == nil { break }
        }
        var around = above.reversed() + touched
        while let line = lineBelow(around[around.count - 1]) {
            around.append(line)
            if line.level == nil { break }
        }
        let first = above.count
        storage.beginEditing()
        defer { storage.endEditing() }
        var from = 0
        while from < around.count {
            // One list, or one line that is none.
            var to = from + 1
            var widest = [Int](repeating: 0, count: NotesText.deepestLevel + 1)
            if let level = around[from].level {
                widest[level] = around[from].digits
                while to < around.count, let level = around[to].level {
                    widest[level] = max(widest[level], around[to].digits)
                    to += 1
                }
            }
            for index in from..<to {
                let line = around[index]
                let paragraph = look.paragraph(level: line.level, digits: line.level.map { widest[$0] } ?? 0,
                                               opens: index == from && index > 0, closes: index == to - 1 && index < around.count - 1)
                if (first..<(first + touched.count)).contains(index) {
                    dress(line, look: look, paragraph: paragraph, unknown: unknown)
                } else if line.range.length > 0 {
                    var same = NSRange()
                    let now = storage.attribute(.paragraphStyle, at: line.range.location, longestEffectiveRange: &same, in: line.range)
                    if same != line.range || !paragraph.isEqual(now) { storage.addAttribute(.paragraphStyle, value: paragraph, range: line.range) }
                }
            }
            from = to
        }
    }

    private func dress(_ line: Line, look: NotesLook, paragraph: NSParagraphStyle, unknown: NotesStyle) {
        func set(_ attributes: [NSAttributedString.Key: Any], _ range: NSRange) {
            guard range.length > 0 else { return }
            var same = NSRange()
            let now = storage.attributes(at: range.location, longestEffectiveRange: &same, in: range)
            if same != range || !(now as NSDictionary).isEqual(to: attributes) { storage.setAttributes(attributes, range: range) }
        }
        set(look.markerAttributes(paragraph: paragraph), NSRange(location: line.range.location, length: line.words.location - line.range.location))
        // The line's end is no letter of a style: a style never crosses it.
        set(look.attributes([], paragraph: paragraph), NSRange(location: NSMaxRange(line.words), length: line.end - NSMaxRange(line.words)))
        var runs: [(NSRange, NotesStyle, String?)] = []
        storage.enumerateAttributes(in: line.words) { attributes, range, _ in
            runs.append((range, (attributes[NotesLook.styleKey] as? Int).map(NotesStyle.init) ?? unknown, attributes[NotesLook.linkKey] as? String))
        }
        for (range, style, link) in runs { set(look.attributes(style, link: link, paragraph: paragraph), range) }
    }

    /// The indents of the line `location` is in, for the letters typed there next.
    func paragraph(at location: Int, look: NotesLook) -> NSParagraphStyle {
        let line = line(at: location)
        guard line.range.length > 0,
              let style = storage.attribute(.paragraphStyle, at: line.range.location, effectiveRange: nil) as? NSParagraphStyle
        else { return look.paragraph(level: nil) }
        return style
    }

    // MARK: Measuring

    /// The view's own layout once it has the width that is asked about. Before that, and while the card is made wider, one beside it:
    /// `UITextView` lets nobody else set the width of its container (it stayed 0, every line then one line, and a card opened a line short).
    private func layout(at width: CGFloat) -> (NSLayoutManager, NSTextContainer) {
        if abs(container.size.width - width) < 0.01 {
            if let other = measure { storage.removeLayoutManager(other.0) }
            measure = nil
            return (layout, container)
        }
        if let measure {
            if measure.1.size.width != width { measure.1.size = CGSize(width: width, height: .greatestFiniteMagnitude) }
            return measure
        }
        let layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        measure = (layout, container)
        return (layout, container)
    }

    /// How tall the text is at `width`, as far as its first `maxLines` lines; one line at least.
    func height(width: CGFloat, maxLines: Int, look: NotesLook) -> CGFloat {
        let one = HighlightGeometry.lineHeight(of: look.font)
        guard storage.length > 0 else { return one.rounded(.up) }
        let (layoutManager, container) = layout(at: width)
        layoutManager.ensureLayout(for: container)
        var glyph = 0, lines = 0, bottom: CGFloat = 0
        let glyphs = layoutManager.numberOfGlyphs
        while glyph < glyphs, lines < maxLines {
            var fragment = NSRange()
            bottom = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &fragment).maxY
            glyph = NSMaxRange(fragment)
            lines += 1
        }
        if glyph < glyphs {
            // The space under the last line in sight belongs to the next.
            let last = layoutManager.characterIndexForGlyph(at: glyph - 1)
            let style = storage.attribute(.paragraphStyle, at: last, effectiveRange: nil) as? NSParagraphStyle
            bottom -= look.lineSpacing + (last >= NSMaxRange(line(at: last).words) ? style?.paragraphSpacing ?? 0 : 0)
        } else if lines < maxLines, layoutManager.extraLineFragmentTextContainer != nil {
            bottom = layoutManager.extraLineFragmentUsedRect.maxY
        }
        return max(bottom, one).rounded(.up)
    }
}
