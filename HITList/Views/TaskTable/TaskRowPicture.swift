#if os(macOS)
import AppKit
import CoreText
import SwiftUI
import HITListCore

/// A task's row in ink: what stands in a row's place until somebody needs the live one (round 45, brief 241).
///
/// A live row costs the main thread 8 ms to bring and half a millisecond in every frame that it moves, its picture a few tenths once, and
/// nobody can tell them apart: each is drawn with the same letters in the same places, to the pixel (`TaskRowPictureTests` lays them over
/// each other, so a change of `TaskRow`'s looks that is not made here too fails there). It answers nothing: the list makes the row live
/// before the mouse, a key or VoiceOver gets to it (`TaskTableController.look`).
final class TaskRowPicture: NSView {
    /// Known to be the live row to the pixel on macOS 27 and a screen of two pixels a point. On macOS 26 it was half a point off (2026-12-31),
    /// and a row would twitch as the mouse comes to it.
    static func isTheLiveRow(scale: CGFloat) -> Bool {
        guard scale == 2 else { return false }
        if #available(macOS 27, *) { return true } else { return false }
    }

    private(set) var facts: TaskRowFacts?
    private var compact = false
    private let ink = Ink()
    /// For the symbols that are outlines: the circle, a lock, the Group's dot.
    private let shapes = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]
    private var shapesUsed = 0

    /// What is drawn is a layer's and not the view's own: AppKit has every view that draws draw its layer again at each step of a scroll,
    /// a tenth of a millisecond for each row in sight.
    private final class Ink: CALayer {
        var draws: (CGContext) -> Void = { _ in }

        override func draw(in context: CGContext) {
            let before = NSGraphicsContext.current
            defer { NSGraphicsContext.current = before }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            if !contentsAreFlipped() {
                context.translateBy(x: 0, y: bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            draws(context)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Every color of a row is one of the web's: twice as many bits would only be twice the work.
        ink.contentsFormat = .RGBA8Uint
        ink.draws = { [weak self] context in MainActor.assumeIsolated { self?.draw(in: context) } }
        for part in [ink] + shapes {
            part.actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "contents", "path", "fillColor", "hidden", "onOrderIn", "onOrderOut"].map { ($0, NSNull()) })
            layer?.addSublayer(part)
        }
        fit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether the whole row can be had in ink. What is laid out by rules that only few rows need is left to SwiftUI.
    static func draws(_ facts: TaskRowFacts, in width: CGFloat) -> Bool {
        let words = width - 2 * ListMetrics.horizontalInset - TaskRowHeight.titleInset, title = facts.titleRoom(in: words)
        let items = facts.items(in: words)
        guard LetterWidths.title.most(facts.title) <= title || TitleLines.isCertain(facts.title, width: title) else { return false }
        return max(TaskRowFacts.width(items), TaskRowFacts.width([facts.group].compactMap(\.self))) <= words
    }

    func show(_ facts: TaskRowFacts, compact: Bool) {
        guard facts != self.facts || compact != self.compact else { return }
        (self.facts, self.compact) = (facts, compact)
        ink.setNeedsDisplay()
    }

    func drawAgain() { ink.setNeedsDisplay() }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit()
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func fit() {
        guard ink.bounds.size != bounds.size || ink.contentsScale != scale else { return }
        ink.contentsScale = scale
        ink.frame = bounds
        ink.setNeedsDisplay()
    }

    // MARK: - Where everything is (`TaskRow`'s stacks)

    private func draw(in context: CGContext) {
        #if DEBUG
        TaskTableRecord.pictures += 1
        #endif
        guard let facts else { return }
        shapesUsed = 0
        defer { for shape in shapes[shapesUsed...] { shape.isHidden = true } }
        let scale = scale, inset = ListMetrics.horizontalInset
        var y = ListMetrics.rowInsets(compact: compact).top
        let left = inset + TaskRowMetrics.checkSize + 2 + TaskRowMetrics.checkGap, right = bounds.width - inset - TaskRowMetrics.checkGap

        put(SymbolInk.of(facts.isChecked ? .check : .circle, facts.checkColor, scale: scale), facts.checkColor,
            in: CGRect(x: inset, y: y + TaskRowMetrics.checkDrop, width: TaskRowMetrics.checkSize + 2, height: TaskRowMetrics.lineHeight), context)

        let room = facts.titleRoom(in: right - left), lines = LetterWidths.title.most(facts.title) <= room ? 1 : TitleLines.count(facts.title, width: room)
        let words = CGFloat(lines) * TitleLines.line, height = max(TaskRowMetrics.lineHeight, words), top = y + (height - words) / 2
        if lines == 1, !facts.isChecked {
            context.setFillColor(NSColor(HITColor.text).cgColor)
            let title = SetWords.of(facts.title, HITType.rowTitleFont)
            put(title.line, x: left, baseline: top + title.baseline, context)
        } else {
            draw(facts, in: CGRect(x: left, y: top, width: room, height: words), context)
        }
        if facts.isHidden {
            put(SymbolInk.of(.lock, HiddenFromClaude.gray, scale: scale), HiddenFromClaude.gray,
                in: CGRect(x: right - TaskRowMetrics.lockWidth, y: top, width: TaskRowMetrics.lockWidth, height: TitleLines.line), context)
        }
        y += height + ListMetrics.rowLineGap

        if let notes = facts.notes {
            context.setFillColor(NSColor(Theme.secondaryText).cgColor)
            put(Self.cut(notes, HITType.rowNotesFont, to: right - left), x: left, baseline: y + SetWords.of(notes, HITType.rowNotesFont).baseline, context)
            y += TaskRowHeight.notesLine + ListMetrics.rowLineGap
        }

        var x = left
        for item in facts.items(in: right - left) {
            x += put(item, x: x, y: y, scale, context) + TaskRowFacts.gap
        }
        if let group = facts.group {
            if facts.arrangement(in: right - left).isTwoLines { y += (facts.items.isEmpty ? 0 : TaskRowHeight.metaLine) + ListMetrics.rowLineGap }
            put(group, x: right - TaskRowFacts.width(group), y: y, scale, context, symbolLast: true)
        }
    }

    /// A title of several lines, or one with a line through it.
    private func draw(_ facts: TaskRowFacts, in place: CGRect, _ context: CGContext) {
        var attributes = TitleLines.attributes
        attributes[.foregroundColor] = NSColor(facts.isChecked ? Theme.secondaryText : HITColor.text)
        context.saveGState()
        defer { context.restoreGState() }
        if facts.isChecked {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.strikethroughColor] = NSColor(Theme.secondaryText)
            // No farther than the words go.
            let width = NSAttributedString(string: facts.title, attributes: attributes).boundingRect(with: CGSize(width: place.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).width
            context.clip(to: CGRect(x: place.minX, y: place.minY, width: (width * 2).rounded(.up) / 2, height: place.height))
        }
        NSAttributedString(string: facts.title, attributes: attributes).draw(with: place, options: [.usesLineFragmentOrigin])
    }

    /// A small thing of the second line, and how wide it is.
    @discardableResult
    private func put(_ item: TaskRowFacts.Item, x: CGFloat, y: CGFloat, _ scale: CGFloat, _ context: CGContext, symbolLast: Bool = false) -> CGFloat {
        var words = CGFloat(0)
        let before = item.symbol.map { symbolLast ? 0 : $0.width + TaskRowFacts.symbolGap } ?? 0
        if let text = item.text {
            let set = SetWords.of(text, HITType.rowMetaFont)
            context.setFillColor(NSColor(item.color).cgColor)
            put(set.line, x: x + before, baseline: y + set.baseline, context)
            words = set.width
        }
        if let look = item.symbol {
            put(SymbolInk.of(look, item.color, scale: scale), item.color,
                in: CGRect(x: symbolLast ? x + words + TaskRowFacts.symbolGap : x, y: y, width: look.width, height: TaskRowHeight.metaLine), context)
        }
        return TaskRowFacts.width(item)
    }

    private func put(_ line: CTLine, x: CGFloat, baseline: CGFloat, _ context: CGContext) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
    }

    /// A symbol in the middle of `room`, on whole pixels; an outline as the layer it is in a live row.
    private func put(_ ink: SymbolInk, _ color: Color, in room: CGRect, _ context: CGContext) {
        let scale = scale, y = room.minY + (room.height - ink.box.height) / 2
        let place = CGRect(x: room.minX, y: (y * scale).rounded() / scale, width: ink.box.width, height: ink.box.height)
        if let outline = ink.outline, shapesUsed < shapes.count {
            let shape = shapes[shapesUsed]
            shapesUsed += 1
            shape.isHidden = false
            shape.frame = outline.frame.offsetBy(dx: place.minX, dy: place.minY)
            shape.path = outline.path
            shape.fillColor = NSColor(color).cgColor
            shape.contentsScale = scale
        } else if let image = ink.image {
            context.saveGState()
            context.interpolationQuality = .none
            context.translateBy(x: 0, y: place.minY + place.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: place.insetBy(dx: -SymbolInk.margin, dy: -SymbolInk.margin))
            context.restoreGState()
        }
    }

    /// The words, and "…" where they are too many.
    private static func cut(_ text: String, _ font: NSFont, to width: CGFloat) -> CTLine {
        let whole = SetWords.of(text, font)
        guard whole.width > width else { return whole.line }
        return CTLineCreateTruncatedLine(whole.line, Double(width), .end, SetWords.of("\u{2026}", font).line) ?? whole.line
    }
}
#endif
