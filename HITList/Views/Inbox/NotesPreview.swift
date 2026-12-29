import CoreText
import SwiftUI
import HITListCore

/// The first lines of a description where it is only shown: Review Inbox's card (round 44). As the editor shows them: words in their
/// styles, lists with their markers, a wrapped line under its words and not under the marker.
struct NotesPreview: View {
    let notes: String
    /// Lines of text, wrapped ones counted; fewer where there is less room, and "…" where there is more to read.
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
                row(line, end: "")
                    .layoutValue(key: IsBlankLine.self, value: line.marker == nil && line.words.text.allSatisfy(\.isWhitespace))
                // For where nothing after it has room.
                row(line, end: "…").accessibilityHidden(true)
            }
            // As high as a line of text is.
            Text(verbatim: " ").accessibilityHidden(true)
        }
        .font(HITType.callout)
        .foregroundStyle(Theme.secondaryText)
        .tint(Theme.accent)
        .accessibilityElement(children: .combine)
    }

    private func row(_ line: TaskNotes.Line, end: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let marker = line.marker {
                // A wide number makes room for itself.
                Text(marker).padding(.trailing, step / 4).frame(minWidth: step, alignment: .leading)
            }
            Text(styled(line.words) + AttributedString(end))
        }
        .padding(.leading, line.marker == nil ? 0 : step * CGFloat(line.level))
        // With no room it takes none and shows nothing, which is how `CappedLines` leaves a line out.
        .frame(minWidth: 0, minHeight: 0, alignment: .topLeading)
        .clipShape(WhereThereIsRoom())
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

/// All of a view with a little around it, for a letter that leans out of its frame; nothing of a view without a size.
private struct WhereThereIsRoom: Shape {
    func path(in rect: CGRect) -> Path { rect.height > 0 ? Path(rect.insetBy(dx: -8, dy: -8)) : Path() }
}

/// Lines under each other, as many as `limit` lines of text and the height that is offered hold, the first in any case. The one that does
/// not fit is cut; where nothing of it fits, the line above it ends in "…". A blank line is half a line of space, and none of the lines.
///
/// Each line comes twice, as it is and with "…" at its end, and after all of them one that is as high as a line of text.
private struct CappedLines: Layout {
    let limit: Int
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(in: proposal, subviews)
        return CGSize(width: places.map { $0.frame.maxX }.max() ?? 0, height: places.last?.frame.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = places(in: proposal, subviews)
        for (index, view) in subviews.enumerated() {
            if let frame = places.first(where: { $0.index == index })?.frame {
                view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(width: proposal.width, height: frame.height))
            } else {
                // Left out: a layout has to put every view somewhere, and outside the bounds it would stretch the card for VoiceOver.
                view.place(at: CGPoint(x: bounds.minX, y: bounds.maxY), proposal: .zero)
            }
        }
    }

    private func places(in room: ProposedViewSize, _ subviews: Subviews) -> [(index: Int, frame: CGRect)] {
        guard let line = subviews.last?.sizeThatFits(.unspecified).height, line > 0 else { return [] }
        // Less than a pixel is a sum that was rounded.
        let height = (room.height ?? .infinity) + 0.3
        var places: [(index: Int, frame: CGRect)] = [], left = limit, isAfterBlank = false
        for index in stride(from: 0, to: subviews.count - 1, by: 2) {
            let view = subviews[index]
            if view[IsBlankLine.self] {
                isAfterBlank = true
                continue
            }
            let y = places.last.map { $0.frame.maxY + gap + (isAfterBlank ? line / 2 : 0) } ?? 0
            isAfterBlank = false
            var rows = min(CGFloat(left), ((height - y) / line).rounded(.down))
            if places.isEmpty { rows = max(1, rows) }
            var size = view.sizeThatFits(ProposedViewSize(width: room.width, height: nil))
            let needed = max(1, (size.height / line).rounded())
            let isCut = needed > rows || y + size.height > height
            if isCut, rows >= 1 {
                size = view.sizeThatFits(ProposedViewSize(width: room.width, height: max(line, min(line * rows + 1, height - y))))
            }
            guard places.isEmpty || (rows >= 1 && y + size.height <= height) else {
                let last = places.removeLast()
                let ended = subviews[last.index + 1].sizeThatFits(ProposedViewSize(width: room.width, height: last.frame.height))
                places.append((last.index + 1, CGRect(origin: last.frame.origin, size: ended)))
                break
            }
            places.append((index, CGRect(origin: CGPoint(x: 0, y: y), size: size)))
            left -= Int(needed)
            // The cut line says so itself.
            if isCut { break }
        }
        return places
    }
}
