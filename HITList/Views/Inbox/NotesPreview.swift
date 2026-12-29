import CoreText
import SwiftUI
import HITListCore

/// The first lines of a description where it is only shown: Review Inbox's card (round 44). As the editor shows them: words in their
/// styles, lists with their markers, a wrapped line under its words and not under the marker.
struct NotesPreview: View {
    let notes: String
    /// Lines of text, wrapped ones counted; "…" where there is more.
    var lineLimit = 8

    #if os(macOS)
    @ScaledMetric(relativeTo: .callout) private var size = 12.0
    /// How far a level is set in, which is also the room of its marker.
    @ScaledMetric(relativeTo: .callout) private var step = 16.0
    private static let lineGap = 2.0
    #else
    @ScaledMetric(relativeTo: .callout) private var size = 16.0
    @ScaledMetric(relativeTo: .callout) private var step = 20.0
    private static let lineGap = 3.0
    #endif

    var body: some View {
        CappedLines(limit: lineLimit, gap: Self.lineGap) {
            // By their places: they are read anew with every change, and none has a state to keep.
            ForEach(Array(TaskNotes.lines(of: notes, atMost: lineLimit + 1).enumerated()), id: \.offset) { _, line in
                if let marker = line.marker {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        // A wide number makes room for itself.
                        Text(marker).padding(.trailing, step / 4).frame(minWidth: step, alignment: .leading)
                        Text(styled(line.words))
                    }
                    .padding(.leading, step * CGFloat(line.level))
                } else {
                    Text(styled(line.words))
                        .layoutValue(key: IsBlankLine.self, value: line.words.text.allSatisfy(\.isWhitespace))
                }
            }
            Text(verbatim: "…").accessibilityHidden(true)
        }
        .font(HITType.callout)
        .foregroundStyle(Theme.secondaryText)
        .tint(Theme.accent)
        .accessibilityElement(children: .combine)
    }

    private func styled(_ words: NotesText) -> AttributedString {
        var out = AttributedString(words.text)
        for span in words.spans {
            guard let range = Range(span.range, in: words.text), let place = Range(range, in: out) else { continue }
            if let font = font(span.style) { out[place].font = font }
            if span.style.contains(.underline) { out[place].underlineStyle = .single }
            if span.style.contains(.strikethrough) { out[place].strikethroughStyle = .single }
            if let url = span.link.flatMap(Self.opened) { out[place].link = url }
        }
        return out
    }

    /// An address a tap may open. Whatever else a description from elsewhere names (a file, another app) is only words.
    private static func opened(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    /// Nil for the description's own. Inter ships no slanted cut, so italics are its letters leaning, as in the editor.
    private func font(_ style: NotesStyle) -> Font? {
        let isBold = style.contains(.bold), isItalic = style.contains(.italic)
        if style.contains(.code) {
            let mono = Font.system(size: size * 0.95, weight: isBold ? .bold : .regular, design: .monospaced)
            return isItalic ? mono.italic() : mono
        }
        guard isBold || isItalic else { return nil }
        guard isItalic else { return HITType.calloutBold }
        var lean = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateWithName(HITFont.postScriptName(isBold ? .bold : .regular) as CFString, size, &lean))
    }
}

private struct IsBlankLine: LayoutValueKey {
    static let defaultValue = false
}

/// Lines under each other until `limit` lines of text are full: the one that does not fit is cut, and the last view, "…", stands under
/// them when a whole line had to go. A blank line is half a line of space, and none of the lines.
private struct CappedLines: Layout {
    let limit: Int
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(width: proposal.width, subviews)
        return CGSize(width: places.map { $0.frame.maxX }.max() ?? 0, height: places.last?.frame.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = places(width: bounds.width, subviews)
        for (index, view) in subviews.enumerated() {
            guard let place = places.first(where: { $0.index == index }) else {
                // Out of sight: a layout has to put every view somewhere.
                view.place(at: CGPoint(x: bounds.minX, y: bounds.minY - 10_000), proposal: .zero)
                continue
            }
            view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + place.frame.minY),
                       proposal: ProposedViewSize(width: bounds.width, height: place.frame.height))
        }
    }

    private func places(width: CGFloat?, _ subviews: Subviews) -> [(index: Int, frame: CGRect)] {
        guard let more = subviews.last else { return [] }
        let dots = more.sizeThatFits(.unspecified), line = dots.height
        var places: [(index: Int, frame: CGRect)] = [], y: CGFloat = 0, left = limit
        // A gap waits for the line after it, so that none stands at the end.
        var space: CGFloat = 0
        for (index, view) in subviews.dropLast().enumerated() {
            if view[IsBlankLine.self] {
                space = line / 2
                continue
            }
            guard left > 0 else {
                places.append((subviews.count - 1, CGRect(origin: CGPoint(x: 0, y: y), size: dots)))
                break
            }
            y += space
            space = 0
            var size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let lines = max(1, Int((size.height / line).rounded()))
            if lines > left { size = view.sizeThatFits(ProposedViewSize(width: width, height: line * CGFloat(left) + 1)) }
            places.append((index, CGRect(origin: CGPoint(x: 0, y: y), size: size)))
            y += size.height + gap
            left -= lines
            // The cut line says so itself.
            if left < 0 { break }
        }
        return places
    }
}
