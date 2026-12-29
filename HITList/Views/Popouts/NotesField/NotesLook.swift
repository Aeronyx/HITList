import SwiftUI
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// How a description looks in its text view (round 44, brief 232): Inter in the size the field always had, bold in Inter's own bold,
/// italic slanted (the app ships no italic cut), code monospaced on a faint ground, links in the accent, a list's markers in grey with
/// their words hanging beside them. Built in SwiftUI each time the field updates, so a theme or a text size reaches it.
struct NotesLook: Equatable {
    /// The editor's card, where the description is a quieter text under the title, and quick add's box, a field like its others.
    enum Place { case card, box }

    var font: HighlightPlatformFont
    var boldFont: HighlightPlatformFont
    var codeFont: HighlightPlatformFont
    var boldCodeFont: HighlightPlatformFont
    var textColor: HighlightPlatformColor
    /// The markers of a list, and the placeholder.
    var quietColor: HighlightPlatformColor
    /// Links and the caret.
    var tint: HighlightPlatformColor
    var codeGround: HighlightPlatformColor

    /// How far each level of a list stands in.
    var step: CGFloat
    var lineSpacing: CGFloat
    /// Between a list and the text around it.
    var listSpacing: CGFloat
    /// Between a marker wider than its step ("100.") and its words.
    static let markerGap: CGFloat = 6
    /// A letter's slant for italic, as much as Inter's own italic has (9.4°).
    static let slant: CGFloat = 0.17

    static func current(_ place: Place, typeSize: DynamicTypeSize) -> NotesLook {
        #if os(macOS)
        let size: CGFloat = place == .card ? 12 : 13
        func scaled(_ font: NSFont) -> NSFont { font }
        #else
        let size: CGFloat = place == .card ? 16 : 17
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        // The styles `HITType.callout` and `.body` grow with.
        let metrics = UIFontMetrics(forTextStyle: place == .card ? .callout : .body)
        func scaled(_ font: UIFont) -> UIFont { metrics.scaledFont(for: font, compatibleWith: traits) }
        #endif
        func inter(_ weight: Font.Weight) -> HighlightPlatformFont {
            HighlightPlatformFont(name: HITFont.postScriptName(weight), size: size) ?? .systemFont(ofSize: size)
        }
        // SF Mono reads larger than Inter at the same size.
        func mono(_ weight: HighlightPlatformFont.Weight) -> HighlightPlatformFont { .monospacedSystemFont(ofSize: size * 0.92, weight: weight) }
        let font = scaled(inter(.regular))
        let ratio = font.pointSize / 16
        return NotesLook(font: font, boldFont: scaled(inter(.bold)), codeFont: scaled(mono(.regular)), boldCodeFont: scaled(mono(.bold)),
                         textColor: HighlightPlatformColor(place == .card ? HITColor.text.opacity(0.85) : HITColor.text),
                         quietColor: HighlightPlatformColor(Theme.secondaryText), tint: HighlightPlatformColor(Theme.accent),
                         codeGround: HighlightPlatformColor(HITColor.text.opacity(0.1)),
                         step: (ratio * 26).rounded(), lineSpacing: (ratio * 3).rounded(), listSpacing: (ratio * 6).rounded())
    }

    // MARK: Attributes

    /// A letter's `NotesStyle` and link as they are kept in the text view; what is drawn is made from them.
    static let styleKey = NSAttributedString.Key("hitlist.notes.style")
    static let linkKey = NSAttributedString.Key("hitlist.notes.link")

    func attributes(_ style: NotesStyle, link: String? = nil, paragraph: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        let isBold = style.contains(.bold), color = link == nil ? textColor : tint
        var attributes: [NSAttributedString.Key: Any] = [
            Self.styleKey: style.rawValue, .paragraphStyle: paragraph, .foregroundColor: color,
            .font: style.contains(.code) ? (isBold ? boldCodeFont : codeFont) : (isBold ? boldFont : font),
        ]
        if let link { attributes[Self.linkKey] = link }
        if style.contains(.italic) { attributes[.obliqueness] = Self.slant }
        if style.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.contains(.code) { attributes[.backgroundColor] = codeGround }
        return attributes
    }

    /// A list's marker and the tabs around it.
    func markerAttributes(paragraph: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: quietColor, .paragraphStyle: paragraph]
    }

    /// `digits`: of the widest number in the list at this level, 0 for bullets: so the words of its items stand on one edge, "9." and
    /// "10." alike. `opens`, `closes`: whether text that is no list stands above or below.
    func paragraph(level: Int?, digits: Int = 0, opens: Bool = false, closes: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        guard let level else { return style }
        let marker = CGFloat(level) * step
        let words = max(marker + step, marker + (digits > 0 ? numberWidth(digits) + Self.markerGap : 0))
        style.tabStops = (0..<level).map { NSTextTab(textAlignment: .left, location: CGFloat($0 + 1) * step) }
            + [NSTextTab(textAlignment: .left, location: words)]
        style.headIndent = words
        if opens { style.paragraphSpacingBefore = listSpacing }
        if closes { style.paragraphSpacing = listSpacing }
        return style
    }

    /// The width of a number with as many digits, rounded up: eights, the widest of Inter's.
    private func numberWidth(_ digits: Int) -> CGFloat {
        NSAttributedString(string: String(repeating: "8", count: digits) + ".", attributes: [.font: font]).size().width.rounded(.up)
    }
}
