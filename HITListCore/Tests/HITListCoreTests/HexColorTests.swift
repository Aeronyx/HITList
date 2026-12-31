import XCTest
@testable import HITListCore

/// Brief 245: a color typed or pasted, the wheel's hue, saturation and brightness, and a color too dark to be read, lifted.
final class HexColorTests: XCTestCase {
    /// The app's palette (`Color.palette`), and the eight themes' backgrounds with the surfaces rows lie on.
    private let palette = ["#E5484D", "#F76B15", "#F5D90A", "#30A46C", "#12A594", "#5E81F4", "#B07CF5", "#E93D82", "#AD7F58", "#9A9A9A"]
    private let backgrounds = ["#14181F", "#161616", "#0B0F1A", "#111612", "#232831", "#16161E", "#181825", "#191724"]

    private func contrast(_ a: HexColor, _ b: HexColor) -> Double {
        let (light, dark) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
        return (light + 0.05) / (dark + 0.05)
    }

    func testWhatIsTypedOrPastedIsReadInAnyOfItsForms() {
        for text in ["#5E81F4", "5E81F4", "#5e81f4", "  #5E81F4\n", "0x5E81F4", "#5E81F4FF"] {
            XCTAssertEqual(HexColor(text)?.hex, "#5E81F4", text)
        }
        XCTAssertEqual(HexColor("#abc")?.hex, "#AABBCC")
        XCTAssertEqual(HexColor("fff")?.hex, "#FFFFFF")
        XCTAssertEqual(HexColor("#000000")?.hex, "#000000")
        for text in ["", "#", "blue", "#5E81F", "#5E81F4A", "#5E81F4AABB", "#5E 81F4", "#GG0000", "#５Ｅ81F4", "0x", "🎨"] {
            XCTAssertNil(HexColor(text), "\"\(text)\" is no color")
        }
    }

    func testTheWheelGivesBackEveryColorItWasGiven() {
        for red in stride(from: 0, through: 255, by: 17) {
            for green in stride(from: 0, through: 255, by: 17) {
                for blue in stride(from: 0, through: 255, by: 17) {
                    let color = HexColor(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
                    XCTAssertEqual(HueColor(color).color.hex, color.hex)
                }
            }
        }
        for hex in palette { XCTAssertEqual(HueColor(HexColor(hex)!).color.hex, hex) }
    }

    func testHueSaturationAndBrightnessStayInTheirBounds() {
        XCTAssertEqual(HueColor(hue: 1.25, saturation: 2, brightness: -1), HueColor(hue: 0.25, saturation: 1, brightness: 0))
        XCTAssertEqual(HueColor(hue: -0.25, saturation: 0.5, brightness: 0.5).hue, 0.75, accuracy: 1e-9)
        XCTAssertEqual(HueColor(hue: 1, saturation: 1, brightness: 1).color.hex, "#FF0000", "all the way around is red again")
        XCTAssertEqual(HueColor(hue: .nan, saturation: 1, brightness: 1).color.hex, "#FF0000")
        let blue = HueColor(HexColor("#5E81F4")!)
        XCTAssertEqual(blue.moved(hue: 0.5).moved(hue: 0.5).hue, blue.hue, accuracy: 1e-9)
        XCTAssertEqual(blue.moved(saturation: 5).saturation, 1)
        XCTAssertEqual(blue.moved(brightness: -5).color.hex, "#000000")
    }

    /// Gray has no hue and black nothing at all: the slider's way to an end and back leads to the color it came from.
    func testAGrayAndBlackKeepWhereTheWheelStood() {
        let blue = HueColor(HexColor("#5E81F4")!)
        let black = HueColor(HexColor("#000000")!, before: blue)
        XCTAssertEqual([black.hue, black.saturation], [blue.hue, blue.saturation])
        let gray = HueColor(HexColor("#808080")!, before: blue)
        XCTAssertEqual(gray.hue, blue.hue)
        XCTAssertEqual(gray.saturation, 0)
        XCTAssertEqual(HueColor(HexColor("#808080")!).hue, 0)
    }

    func testAColorTooDarkToReadIsLiftedAndNoOther() {
        for hex in palette {
            XCTAssertEqual(HexColor(hex)!.readable.hex, hex, "HITList's own are drawn as they are")
        }
        for hex in ["#000000", "#14181F", "#1A1A2E", "#0000FF", "#00008B", "#4B0082", "#800000", "#3D0C02", "#003300", "#222222", "#2F1B41"] {
            let picked = HexColor(hex)!, drawn = picked.readable
            XCTAssertGreaterThanOrEqual(drawn.luminance, HexColor.leastLuminance - 0.001, hex)
            XCTAssertLessThan(drawn.luminance, HexColor.leastLuminance + 0.02, "\(hex): no further than it takes")
            for background in backgrounds {
                XCTAssertGreaterThanOrEqual(contrast(drawn, HexColor(background)!), 3, "\(hex) on \(background)")
            }
            let before = HueColor(picked), after = HueColor(drawn)
            if before.saturation > 0.05 {
                let turned = abs(before.hue - after.hue)
                XCTAssertLessThan(min(turned, 1 - turned), 0.02, "\(hex) keeps its hue")
            } else {
                XCTAssertLessThan(after.saturation, 0.05, "\(hex): a gray stays gray")
            }
        }
        XCTAssertEqual(HexColor("#000000")!.readable.hex, "#767676", "black is drawn as a gray")
    }

    func testAColorHasTheNameAnybodyWouldGiveIt() {
        let names = ["#E5484D": "Red", "#F76B15": "Orange", "#F5D90A": "Yellow", "#30A46C": "Green", "#12A594": "Teal", "#5E81F4": "Blue",
                     "#B07CF5": "Purple", "#E93D82": "Pink", "#9A9A9A": "Gray", "#FFFFFF": "White", "#000000": "Black", "#FF0040": "Red"]
        for (hex, name) in names { XCTAssertEqual(HueColor(HexColor(hex)!).name, name, hex) }
    }
}
