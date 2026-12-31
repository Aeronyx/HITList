#if os(macOS)
import CoreGraphics

/// Two pictures of one size, laid over each other (round 45, brief 241).
enum PixelDifference {
    /// Where two pictures differ by more than `least` of 255 (4: nobody sees it), in points from the top left, and in how many pixels.
    static func between(_ a: CGImage, _ b: CGImage, below top: CGFloat = 0, least: Int = 4) -> (place: CGRect, pixels: Int, most: Int) {
        guard a.width == b.width, a.height == b.height, let p = a.dataProvider?.data.flatMap(CFDataGetBytePtr), let q = b.dataProvider?.data.flatMap(CFDataGetBytePtr) else { return (.infinite, .max, .max) }
        var place = CGRect.null, pixels = 0, most = 0
        for y in Int(top * 2)..<a.height {
            for x in 0..<a.width {
                let i = y * a.bytesPerRow + x * 4, j = y * b.bytesPerRow + x * 4
                let far = max(abs(Int(p[i]) - Int(q[j])), abs(Int(p[i + 1]) - Int(q[j + 1])), abs(Int(p[i + 2]) - Int(q[j + 2])))
                guard far > least else { continue }
                most = max(most, far)
                pixels += 1
                place = place.union(CGRect(x: Double(x) / 2, y: Double(y) / 2, width: 0.5, height: 0.5))
            }
        }
        return (place, pixels, most)
    }
}
#endif
