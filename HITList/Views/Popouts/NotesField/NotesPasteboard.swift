import SwiftUI
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A description's words on the pasteboard (round 44, brief 232).
///
/// Copied: the Markdown for HITList itself, styled text (RTF) for other apps, and the plain words. Pasted: the first of ours, styled text
/// with a style in it, and plain text read as Markdown, which is how Claude and most apps with styles hand theirs over. Of styled text
/// only what a description has is taken: bold, italic, underline, strikethrough, links and lists; never a font, a size or a colour.
/// Never HTML: reading it starts WebKit on the main thread and may fetch what a stranger's page names.
@MainActor
enum NotesPasteboard {
    /// The Markdown, by a name of our own: known to be words with marks and not letters that look like them.
    static let markdownType = "com.trammells.hitlist.notes"
    /// Beside it when whole words were copied: pasted among others they want a space (`NotesEditor.spaced`). The Mac's own mark for the same is
    /// read and written too.
    static let wordsType = "com.trammells.hitlist.words"
    private static let rtfType = "public.rtf", rtfdType = "com.apple.flat-rtfd"

    #if os(iOS)
    static func write(_ notes: NotesText, areWords: Bool = false) {
        var item: [String: Any] = [markdownType: Data(notes.markdown(over: "").utf8), "public.utf8-plain-text": words(notes)]
        if let rtf = rtf(notes) { item[rtfType] = rtf }
        if areWords { item[wordsType] = Data([1]) }
        UIPasteboard.general.items = [item]
    }

    /// Nil when there is nothing here to read as words.
    static func read(_ pasteboard: UIPasteboard = .general) -> NotesText? {
        read(data: { pasteboard.data(forPasteboardType: $0) }, string: { pasteboard.string ?? pasteboard.url?.absoluteString })
    }

    static func holdsWords(_ pasteboard: UIPasteboard = .general) -> Bool { pasteboard.contains(pasteboardTypes: [wordsType]) }
    #else
    private static let marks: [NSPasteboard.PasteboardType] = [.init(wordsType), .init("NeXT smart paste pasteboard type")]
    static let written: [NSPasteboard.PasteboardType] = [.init(markdownType), .rtf, .string]
    static let readable: [NSPasteboard.PasteboardType] = [.init(markdownType), .rtf, .rtfd, .string]

    static func write(_ notes: NotesText, areWords: Bool = false, to pasteboard: NSPasteboard) {
        pasteboard.declareTypes(written + (areWords ? marks : []), owner: nil)
        for type in written { _ = write(notes, type: type, to: pasteboard) }
        if areWords { for mark in marks { pasteboard.setData(Data([1]), forType: mark) } }
    }

    static func holdsWords(_ pasteboard: NSPasteboard) -> Bool { pasteboard.availableType(from: marks) != nil }

    static func write(_ notes: NotesText, type: NSPasteboard.PasteboardType, to pasteboard: NSPasteboard) -> Bool {
        switch type {
        case .init(markdownType): pasteboard.setData(Data(notes.markdown(over: "").utf8), forType: type)
        case .rtf: rtf(notes).map { pasteboard.setData($0, forType: type) } ?? false
        default: pasteboard.setString(words(notes), forType: .string)
        }
    }

    static func read(_ pasteboard: NSPasteboard) -> NotesText? {
        read(data: { pasteboard.data(forType: .init($0)) }, string: { pasteboard.string(forType: .string) })
    }
    #endif

    private static func read(data: (String) -> Data?, string: () -> String?) -> NotesText? {
        if let markdown = data(markdownType).flatMap({ String(data: $0, encoding: .utf8) }) { return NotesText(markdown: markdown) }
        for (type, kind) in [(rtfType, NSAttributedString.DocumentType.rtf), (rtfdType, .rtfd)] {
            guard let data = data(type), let styled = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil),
                  case let notes = notes(styled), notes.isStyled else { continue }
            return notes
        }
        // Nothing but letters, however they were dressed: the plain words may be Markdown.
        return string().map { NotesText(markdown: $0) }
    }

    /// The words as plain text has them: "• " and "1. ", without a mark.
    private static func words(_ notes: NotesText) -> String { TaskNotes.plain(notes.markdown(over: "")) }

    // MARK: Styled text

    /// For other apps: black on white in Helvetica, as any text without a wish of its own.
    static func rtf(_ notes: NotesText) -> Data? {
        func font(_ style: NotesStyle) -> HighlightPlatformFont {
            let name = style.contains(.code) ? "Courier" : "Helvetica"
            let traits = (style.contains(.bold) ? "Bold" : "") + (style.contains(.italic) ? "Oblique" : "")
            return HighlightPlatformFont(name: traits.isEmpty ? name : name + "-" + traits, size: 12) ?? .systemFont(ofSize: 12)
        }
        let letters = NSMutableAttributedString(string: notes.text, attributes: [.font: font([])])
        for span in notes.spans {
            letters.addAttribute(.font, value: font(span.style), range: span.range)
            if span.style.contains(.underline) { letters.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span.range) }
            if span.style.contains(.strikethrough) { letters.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range) }
            if let url = span.link.flatMap(NotesLink.url) { letters.addAttribute(.link, value: url, range: span.range) }
        }
        return try? letters.data(from: NSRange(location: 0, length: letters.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// What of `styled` a description keeps.
    static func notes(_ styled: NSAttributedString) -> NotesText {
        let string = styled.string as NSString
        var text = "", spans: [NotesSpan] = [], at = 0, numbers: [Int: Int] = [:]
        while at < string.length {
            var end = 0, contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: at, length: 0))
            var words = NSRange(location: at, length: contentsEnd - at)
            if at < contentsEnd, let lists = (styled.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.textLists,
               let list = lists.last {
                let level = min(lists.count - 1, NotesText.deepestLevel)
                let marker = marker(in: string, of: words)
                words = NSRange(location: words.location + marker.length, length: words.length - marker.length)
                numbers = numbers.filter { $0.key <= level }
                text += String(repeating: "\t", count: level)
                if list.markerFormat == .decimal || marker.number != nil {
                    let number = marker.number ?? (numbers[level] ?? 0) + 1
                    numbers[level] = number
                    text += "\(min(number, 999)).\t"
                } else {
                    numbers[level] = nil
                    text += "•\t"
                }
            } else {
                numbers = [:]
            }
            styled.enumerateAttributes(in: words) { attributes, range, _ in
                // A picture is no word, and a line break inside a paragraph is a line.
                let letters = string.substring(with: range).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{2028}", with: "\n")
                let style = style(attributes), link = link(attributes)
                for (index, piece) in letters.components(separatedBy: "\n").enumerated() {
                    if index > 0 { text += "\n" }
                    if !piece.isEmpty, !style.isEmpty || link != nil {
                        let new = NSRange(location: text.utf16.count, length: piece.utf16.count)
                        if let last = spans.last, last.style == style, last.link == link, NSMaxRange(last.range) == new.location {
                            spans[spans.count - 1].range.length += new.length
                        } else {
                            spans.append(NotesSpan(range: new, style: style, link: link))
                        }
                    }
                    text += piece
                }
            }
            if contentsEnd < end { text += "\n" }
            at = end
        }
        return NotesText(text: text, spans: spans)
    }

    /// The marker that stands as letters at a list's line ("\t•\t", "\t3.\t"), its length and its number. macOS and iOS 27 leave it out of
    /// what they read, and then the line begins with its words, which may have tabs of their own.
    private static func marker(in string: NSString, of line: NSRange) -> (length: Int, number: Int?) {
        let start = string.substring(with: NSRange(location: line.location, length: min(line.length, 12)))
        let parts = start.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        // An empty part, the marker, the words; some apps leave the first tab out. A word or a number alone is no marker.
        guard parts.count >= 2, let marker = parts.prefix(2).first(where: { !$0.isEmpty }), marker.utf16.count <= 5,
              !marker.contains(where: { $0.isLetter || $0.isNumber }) || marker.last == "." || marker.last == ")",
              let from = start.range(of: marker + "\t") else { return (0, nil) }
        let digits = marker.prefix { $0.isASCII && $0.isNumber }
        return (start[..<from.upperBound].utf16.count, digits.isEmpty ? nil : Int(digits))
    }

    private static func link(_ attributes: [NSAttributedString.Key: Any]) -> String? {
        ((attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String).flatMap { NotesLink.url($0) == nil ? nil : $0 }
    }

    private static func style(_ attributes: [NSAttributedString.Key: Any]) -> NotesStyle {
        var style: NotesStyle = []
        if let font = attributes[.font] as? HighlightPlatformFont {
            #if os(iOS)
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.traitBold) { style.insert(.bold) }
            if traits.contains(.traitItalic) { style.insert(.italic) }
            #else
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.bold) { style.insert(.bold) }
            if traits.contains(.italic) { style.insert(.italic) }
            #endif
        }
        if (attributes[.obliqueness] as? CGFloat ?? 0) > 0 { style.insert(.italic) }
        // A link's own underline is its look elsewhere, not a style.
        if (attributes[.underlineStyle] as? Int ?? 0) != 0, attributes[.link] == nil { style.insert(.underline) }
        if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { style.insert(.strikethrough) }
        return style
    }
}

private extension NotesText {
    /// More than letters: a style, a link or a list.
    var isStyled: Bool { !spans.isEmpty || text.contains("•\t") || text.contains(".\t") }
}
