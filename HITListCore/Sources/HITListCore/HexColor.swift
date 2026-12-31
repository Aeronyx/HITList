import Foundation

/// A color as a Group, a label or a filter keeps it, "#5E81F4" (brief 245: with the color wheel it can be any). Reads what
/// somebody types or pastes, and lifts one too dark for HITList's backgrounds until it can be told from them. sRGB.
public struct HexColor: Hashable, Sendable {
    /// Each 0 to 1.
    public let red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        func held(_ part: Double) -> Double { min(1, max(0, part)) }
        self.red = held(red)
        self.green = held(green)
        self.blue = held(blue)
    }

    /// "#5E81F4", "5e81f4", " #abc ", "0x5E81F4": six digits or three, in any case. Of eight the last two, how opaque it is,
    /// are left out. Nil for what is no color.
    public init?(_ text: String) {
        var digits: [UInt8] = []
        digits.reserveCapacity(8)
        var start = text.utf8[...]
        while let first = start.first, first == 0x20 || (0x09...0x0D).contains(first) { start.removeFirst() }
        while let last = start.last, last == 0x20 || (0x09...0x0D).contains(last) { start.removeLast() }
        if start.first == UInt8(ascii: "#") {
            start.removeFirst()
        } else if start.count > 2, start.first == UInt8(ascii: "0"), start.dropFirst().first.map({ $0 | 0x20 }) == UInt8(ascii: "x") {
            start.removeFirst(2)
        }
        for byte in start {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digits.append(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digits.append(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digits.append(byte - UInt8(ascii: "A") + 10)
            default: return nil
            }
            if digits.count > 8 { return nil }
        }
        switch digits.count {
        case 3: digits = digits.flatMap { [$0, $0] }
        case 6, 8: break
        default: return nil
        }
        func part(_ at: Int) -> Double { Double(digits[at] << 4 | digits[at + 1]) / 255 }
        self.init(red: part(0), green: part(2), blue: part(4))
    }

    /// "#5E81F4".
    public var hex: String {
        "#" + [red, green, blue].map { part in
            let byte = String(UInt8((part * 255).rounded()), radix: 16, uppercase: true)
            return byte.count == 1 ? "0" + byte : byte
        }.joined()
    }

    /// How much light it gives, 0 (black) to 1 (white), as the contrast rules reckon it (WCAG).
    public var luminance: Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The least light a color is drawn with. The darkest of HITList's own colors, the red, has 0.21; this is 3.9 to 1 against
    /// Slate's background and 3 to 1 or more against every theme's.
    public static let leastLuminance = 0.18

    /// The color as it is drawn: itself, or, when it would be lost on a dark background, first as much brighter as it takes, and
    /// once that hue gives no more light, paler. Navy becomes a blue and black a gray; what is stored stays as it was picked.
    public var readable: HexColor {
        guard luminance < Self.leastLuminance else { return self }
        let picked = HueColor(self)
        func lifted(_ made: (Double) -> HueColor) -> HexColor {
            var low = 0.0, high = 1.0
            for _ in 0..<12 {
                let middle = (low + high) / 2
                if made(middle).color.luminance < Self.leastLuminance { low = middle } else { high = middle }
            }
            return made(high).color
        }
        let brightest = HueColor(hue: picked.hue, saturation: picked.saturation, brightness: 1)
        if brightest.color.luminance >= Self.leastLuminance {
            return lifted { HueColor(hue: picked.hue, saturation: picked.saturation,
                                     brightness: picked.brightness + (1 - picked.brightness) * $0) }
        }
        return lifted { HueColor(hue: picked.hue, saturation: picked.saturation * (1 - $0), brightness: 1) }
    }
}

/// The same color as the wheel moves it: a hue around the disc, a saturation from its middle to its edge, a brightness beside it.
public struct HueColor: Hashable, Sendable {
    /// Around the disc: 0 is red, a third green, two thirds blue, and 1 is 0 again.
    public private(set) var hue: Double
    /// 0 (gray) to 1.
    public private(set) var saturation: Double
    /// 0 (black) to 1.
    public private(set) var brightness: Double

    public init(hue: Double, saturation: Double, brightness: Double) {
        let turned = hue.isFinite ? hue - hue.rounded(.down) : 0
        self.hue = turned >= 1 ? 0 : turned
        self.saturation = min(1, max(0, saturation))
        self.brightness = min(1, max(0, brightness))
    }

    /// Of a color. A gray has no hue, and black no saturation either: those are taken from where the wheel stood `before`, so
    /// that a slider moved to an end and back again returns to the color it came from.
    public init(_ color: HexColor, before: HueColor? = nil) {
        let high = max(color.red, color.green, color.blue), low = min(color.red, color.green, color.blue), apart = high - low
        var turn = before?.hue ?? 0
        if apart > 0 {
            if high == color.red {
                turn = (color.green - color.blue) / apart
            } else if high == color.green {
                turn = 2 + (color.blue - color.red) / apart
            } else {
                turn = 4 + (color.red - color.green) / apart
            }
            turn /= 6
        }
        self.init(hue: turn, saturation: high > 0 ? apart / high : before?.saturation ?? 0, brightness: high)
    }

    public var color: HexColor {
        let turn = hue * 6, sixth = Int(turn), part = turn - Double(sixth)
        let least = brightness * (1 - saturation), falling = brightness * (1 - saturation * part), rising = brightness * (1 - saturation * (1 - part))
        switch sixth {
        case 0: return HexColor(red: brightness, green: rising, blue: least)
        case 1: return HexColor(red: falling, green: brightness, blue: least)
        case 2: return HexColor(red: least, green: brightness, blue: rising)
        case 3: return HexColor(red: least, green: falling, blue: brightness)
        case 4: return HexColor(red: rising, green: least, blue: brightness)
        default: return HexColor(red: brightness, green: least, blue: falling)
        }
    }

    /// The wheel moved by hand or by a key: each by so much, around the disc and from end to end.
    public func moved(hue turn: Double = 0, saturation more: Double = 0, brightness lighter: Double = 0) -> HueColor {
        HueColor(hue: hue + turn, saturation: saturation + more, brightness: brightness + lighter)
    }

    /// What anybody would call it, for whoever hears it instead of seeing it: "Blue".
    public var name: String {
        if brightness < 0.08 { return "Black" }
        if saturation < 0.08 { return brightness > 0.95 ? "White" : "Gray" }
        switch hue * 360 {
        case ..<14: return "Red"
        case ..<42: return "Orange"
        case ..<68: return "Yellow"
        case ..<165: return "Green"
        case ..<195: return "Teal"
        case ..<250: return "Blue"
        case ..<290: return "Purple"
        case ..<342: return "Pink"
        default: return "Red"
        }
    }
}
