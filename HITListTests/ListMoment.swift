import CoreGraphics
import Foundation

/// What a list looked like at one moment of a film of it (`MacListStage`, `PhoneListStage`): where its rows were seen, in points from
/// the window's top, and how much of them showed through.
struct ListMoment {
    let time: TimeInterval
    let offset: CGFloat
    var tops: [String: CGFloat] = [:]
    var opacities: [String: Double] = [:]
}

extension [ListMoment] {
    /// Whether the film can tell how something got from place to place: on a Mac with a lot to do whole movements fall between two
    /// looks, and only where they began and ended is known.
    var isSmooth: Bool { count > 2 && !zip(self, dropFirst()).contains { $1.time - $0.time > 0.06 } }

    func tops(_ name: String) -> [CGFloat] { compactMap { $0.tops[name] } }

    /// When `name` was first seen somewhere else than at the beginning.
    func setsOut(_ name: String) -> ListMoment? {
        guard let from = first?.tops[name] else { return nil }
        return first { abs(($0.tops[name] ?? from) - from) > 0.5 }
    }
}
