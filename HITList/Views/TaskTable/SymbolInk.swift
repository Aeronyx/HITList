#if os(macOS)
import AppKit
import SwiftUI

/// A symbol as SwiftUI draws it, taken once from a view of SwiftUI's that nobody sees, to be put down as often as wanted (round 45).
/// `ImageRenderer` draws the small ones differently, and so does `NSImage`: a row in ink would be seen to change into a live one.
@MainActor
struct SymbolInk {
    /// The room it takes in a line, and where in that room it is.
    let box: CGSize
    /// A circle or a dot is an outline to Core Animation, which fills it as it goes to the screen.
    let outline: (path: CGPath, frame: CGRect)?
    /// Any other is an image, in its color, with a margin round the box: a symbol may be wider than its room.
    let image: CGImage?
    static let margin: CGFloat = 2

    struct Look: Hashable {
        let name: String
        let size: CGFloat
        let weight: Font.Weight
        let width: CGFloat

        static let circle = Look(name: "circle", size: TaskRowMetrics.checkSize, weight: TaskRowMetrics.checkWeight, width: TaskRowMetrics.checkSize + 2)
        static let check = Look(name: "checkmark.circle.fill", size: TaskRowMetrics.checkSize, weight: TaskRowMetrics.checkWeight, width: TaskRowMetrics.checkSize + 2)
        /// On the second line (`MetaItem`).
        static func small(_ name: String, size: CGFloat = 11) -> Look { Look(name: name, size: size, weight: TaskRowMetrics.metaIconWeight, width: 12) }
        /// A Group's.
        static let dot = small("circle.fill", size: 8)
        /// At the end of the title's line (`TaskRowLock`).
        static let lock = Look(name: HiddenFromClaude.symbol, size: TaskRowMetrics.lockSize, weight: TaskRowMetrics.metaIconWeight, width: TaskRowMetrics.lockWidth)
    }

    private struct Key: Hashable { let look: Look, color: Color, scale: CGFloat }
    private static var kept: [Key: SymbolInk] = [:]

    static func of(_ look: Look, _ color: Color, scale: CGFloat) -> SymbolInk {
        let key = Key(look: look, color: color, scale: scale)
        if let known = kept[key] { return known }
        let new = take(look, color, scale)
        kept[key] = new
        return new
    }

    private static let window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        return window
    }()

    private static func take(_ look: Look, _ color: Color, _ scale: CGFloat) -> SymbolInk {
        let host = NSHostingView(rootView: Image(systemName: look.name).font(.system(size: look.size, weight: look.weight)).foregroundStyle(color)
            .frame(width: look.width).environment(\.displayScale, scale).environment(\.colorScheme, .dark))
        host.wantsLayer = true
        window.contentView = host
        defer { window.contentView = nil }
        let box = host.fittingSize
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: box)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        guard let layer = host.layer else { return SymbolInk(box: box, outline: nil, image: nil) }
        func all(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(all) }
        let layers = all(layer)
        if let shape = layers.lazy.compactMap({ $0 as? CAShapeLayer }).first, let path = shape.path, let holder = shape.superlayer {
            return SymbolInk(box: box, outline: (path, holder.convert(holder.bounds, to: layer)), image: nil)
        }
        let context = CGContext(data: nil, width: Int((box.width + 2 * margin) * scale), height: Int((box.height + 2 * margin) * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        // The image upright: the view counts from its top.
        context?.translateBy(x: margin * scale, y: (box.height + margin) * scale)
        context?.scaleBy(x: scale, y: -scale)
        if let context { layer.render(in: context) }
        return SymbolInk(box: box, outline: nil, image: context?.makeImage())
    }
}
#endif
