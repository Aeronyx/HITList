import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 245 (George: "provide a color wheel for Group colors"): what a point of the disc means, and the wheel itself worked
/// with a mouse and the keyboard, made up in this process alone. The colors' arithmetic is core's (`HexColorTests`).
@MainActor
final class ColorWheelTests: XCTestCase {
    private let blue = HueColor(HexColor("#5E81F4")!)

    // MARK: The disc

    func testEveryPointOfTheDiscIsTheColorDrawnThere() {
        let size: CGFloat = 200
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 200, y: 100), on: size, from: blue).name, "Red")
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 100, y: 200), on: size, from: blue).hue, 0.25, accuracy: 1e-9, "clockwise, as it is drawn")
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 0, y: 100), on: size, from: blue).hue, 0.5, accuracy: 1e-9)
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 150, y: 100), on: size, from: blue).saturation, 0.5, accuracy: 1e-9)
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 900, y: 100), on: size, from: blue).saturation, 1, "past the edge is the edge")
        let gray = HITColorWheel.picked(at: CGPoint(x: 103, y: 102), on: size, from: blue)
        XCTAssertEqual([gray.saturation, gray.hue], [0, blue.hue], "about the middle all is gray, and the hue waits")
        // The knob stands where it was put, and a color stands where it is picked.
        for hex in ["#5E81F4", "#F5D90A", "#E93D82", "#123456", "#FFFFFF"] {
            let color = HueColor(HexColor(hex)!), place = HITColorWheel.place(of: color, on: size)
            let again = HITColorWheel.picked(at: CGPoint(x: 100 + place.width, y: 100 + place.height), on: size, from: color)
            if color.brightness > HITColorWheel.tooDarkToPick { XCTAssertEqual(again.color.hex, hex) }
        }
    }

    func testAHuePickedFromTheDarkCanBeSeen() {
        let black = HueColor(HexColor("#000000")!)
        XCTAssertGreaterThan(HITColorWheel.picked(at: CGPoint(x: 200, y: 100), on: 200, from: black).brightness, 0.8)
        let dim = HueColor(hue: 0.6, saturation: 0.5, brightness: 0.5)
        XCTAssertEqual(HITColorWheel.picked(at: CGPoint(x: 200, y: 100), on: 200, from: dim).brightness, 0.5, "otherwise the slider's is kept")
    }

    func testWhatCanStillBecomeAHexValue() {
        for text in ["", "#", "5", "#5E81", "5e81f4", "#5E81F4"] { XCTAssertTrue(HITColorWheel.mayBecomeAColor(text), text) }
        for text in ["blue!", "#5E81F4A", "5E 81", "##", "#GG"] { XCTAssertFalse(HITColorWheel.mayBecomeAColor(text), text) }
    }

    // MARK: Where stored colors are drawn

    func testAStoredColorIsDrawnAsItIsUnlessItIsTooDark() {
        for entry in Color.palette { XCTAssertEqual(hex(Color(itemHex: entry.hex)), entry.hex, entry.name) }
        XCTAssertEqual(hex(Color(itemHex: "#1A1A2E")), HexColor("#1A1A2E")!.readable.hex)
        XCTAssertNotEqual(hex(Color(itemHex: "#1A1A2E")), "#1A1A2E")
        XCTAssertEqual(hex(Color(hex: "#1A1A2E")), "#1A1A2E", "a theme's own dark colors stay")
        XCTAssertEqual(hex(Color(itemHex: "nothing")), hex(Color(hex: "nothing")))
    }

    /// Every view that draws a Group's, a label's or a filter's color asks for it as it is drawn.
    func testEveryViewDrawsAStoredColorSoThatItCanBeRead() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        // These are HITList's own constants, or Apple Calendar's colors.
        let other = ["SharedTasksGroup.colorHex", "template.colorHex", "calendar.colorHex", "event.colorHex"]
        for folder in ["HITList/Views", "HITListWidgets", "HITListShare"] {
            guard let walker = FileManager.default.enumerator(at: checkout.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                files += 1
                for line in text.split(separator: "\n") where line.contains("Color(hex:") && line.lowercased().contains("colorhex") {
                    XCTAssertTrue(other.contains { line.contains($0) } || line.contains("Color(itemHex:"),
                                  "\(url.lastPathComponent): Color(itemHex:) for a stored color: \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        guard files > 50 else { throw XCTSkip("this test host can't read the sources") }
    }

    private func hex(_ color: Color) -> String {
        let it = color.resolve(in: EnvironmentValues())
        return HexColor(red: Double(it.red), green: Double(it.green), blue: Double(it.blue)).hex
    }

    #if os(macOS)
    // MARK: Worked by hand

    @Observable final class Picked { var hex = "#5E81F4" }

    private struct Page: View {
        @Bindable var picked: Picked
        var body: some View {
            HITColorWheel(selection: $picked.hex, preview: .group("Work"))
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.surface)
        }
    }

    /// A window that takes the keys, and a page that takes the first click, though the app is not in front: nobody may be at this
    /// Mac. (AppKit gives a click on a window behind others to a button, and to a gesture only when the view says so.)
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }
    private final class FirstMouse<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// The wheel in a window: the disc at its top left, the controls beside it.
    @MainActor private final class Stage {
        let picked = Picked()
        let window: NSWindow
        private let host: NSView
        let disc = HITColorWheel.discSize

        init() {
            window = KeyWindow(contentRect: NSRect(x: -4000, y: -4000, width: 430, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            host = FirstMouse(rootView: Page(picked: picked).preferredColorScheme(.dark))
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            EventLoop.wait(0.4)
        }

        func close() {
            window.contentView = nil
            window.orderOut(nil)
            window.close()
        }

        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: host.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }

        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            window.sendEvent(event(type, x, y))
            EventLoop.wait(0.05)
        }

        /// The button's release waits in the queue as it goes down: macOS 26's text fields stand still in a press until they hear of it, on
        /// macOS 27 it is the app's to hand on.
        func click(_ x: CGFloat, _ y: CGFloat) {
            NSApp.postEvent(event(.leftMouseUp, x, y), atStart: false)
            window.sendEvent(event(.leftMouseDown, x, y))
            EventLoop.turn(0.05)
        }

        /// A point of the disc, from its middle, in halves of it.
        func onDisc(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat) { (20 + disc / 2 * (1 + x), 20 + disc / 2 * (1 + y)) }

        func press(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, characters: characters,
                                                  charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
            }
            EventLoop.wait(0.05)
        }

        /// The hex field with the caret in it, once all of its text is marked, or after three seconds as it is.
        func fieldMarked() -> NSTextView? {
            for _ in 0..<60 {
                if let field = window.firstResponder as? NSTextView, field.selectedRange().length > 0 { break }
                EventLoop.wait(0.05)
            }
            return window.firstResponder as? NSTextView
        }
    }

    func testTheMouseOnTheDiscAndTheSlider() throws {
        let stage = Stage()
        defer { stage.close() }
        let start = blue
        var (x, y) = stage.onDisc(1, 0)
        stage.mouse(.leftMouseDown, x, y)
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).name, "Red", "at once, as the button goes down")
        (x, y) = stage.onDisc(0, 0.9)
        stage.mouse(.leftMouseDragged, x, y)
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).name, "Green")
        (x, y) = stage.onDisc(-3, 0)
        stage.mouse(.leftMouseDragged, x, y)
        stage.mouse(.leftMouseUp, x, y)
        let teal = HueColor(HexColor(stage.picked.hex)!)
        XCTAssertEqual(teal.hue, 0.5, accuracy: 0.01, "held past the edge it goes around with the mouse")
        XCTAssertEqual(teal.saturation, 1, accuracy: 0.01)
        XCTAssertEqual(teal.brightness, start.brightness, accuracy: 0.01, "the disc leaves the brightness alone")

        // The slider: the middle of the column beside the disc.
        let left = 20 + stage.disc + 24, right: CGFloat = 410
        let height = 20 + stage.disc / 2
        stage.click((left + right) / 2, height)
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).brightness, 0.5, accuracy: 0.06)
        stage.click(left + 1, height)
        XCTAssertEqual(stage.picked.hex, "#000000")
        stage.click(right - 1, height)
        let back = HueColor(HexColor(stage.picked.hex)!)
        XCTAssertEqual([back.hue, back.saturation], [0.5, 1], "to black and back it is the same color")
    }

    func testTheArrowsMoveWhatWasClickedLast() throws {
        let stage = Stage()
        defer { stage.close() }
        let (x, y) = stage.onDisc(0.5, 0)
        stage.click(x, y)
        let before = HueColor(HexColor(stage.picked.hex)!)
        for _ in 0..<5 { stage.press("\u{F703}", 124, [.function, .numericPad]) }
        let turned = HueColor(HexColor(stage.picked.hex)!)
        XCTAssertEqual(turned.hue * 360, before.hue * 360 + 10, accuracy: 1.5, "→ is two degrees of hue")
        stage.press("\u{F700}", 126, [.function, .numericPad, .shift])
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).saturation, turned.saturation + 0.1, accuracy: 0.02, "Shift ↑ is five steps of saturation")

        stage.click(20 + stage.disc + 24 + 100, 20 + stage.disc / 2)
        let bright = HueColor(HexColor(stage.picked.hex)!).brightness
        stage.press("\u{F702}", 123, [.function, .numericPad])
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).brightness, bright - 0.02, accuracy: 0.006, "← on the slider is a little darker")
    }

    func testAHexValueTypedOrPastedMovesTheWheel() throws {
        let stage = Stage()
        defer { stage.close() }
        // The field is the lowest of the column.
        stage.click(20 + stage.disc + 24 + 30, 20 + stage.disc / 2 + 46)
        let field = try XCTUnwrap(stage.fieldMarked(), "the caret is in the field")
        XCTAssertEqual(field.string, "#5E81F4")
        XCTAssertEqual(field.selectedRange().length, 7, "all of it marked, so that typing takes its place")
        field.insertText("30a4", replacementRange: field.selectedRange())
        EventLoop.wait(0.1)
        XCTAssertEqual(stage.picked.hex, "#5E81F4", "half a color changes nothing")
        field.insertText("6c", replacementRange: field.selectedRange())
        EventLoop.wait(0.1)
        XCTAssertEqual(stage.picked.hex, "#30A46C")
        // Pasted behind what is there, as one does without marking it first.
        field.insertText(" #E93D82", replacementRange: NSRange(location: (field.string as NSString).length, length: 0))
        EventLoop.wait(0.1)
        XCTAssertEqual(stage.picked.hex, "#E93D82")
        // Nonsense and Return: the color stays, and the field says it.
        field.insertText("blue", replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
        stage.press("\r", 36)
        EventLoop.wait(0.2)
        XCTAssertEqual(stage.picked.hex, "#E93D82")
        // Three digits are a color with Return.
        stage.click(20 + stage.disc + 24 + 30, 20 + stage.disc / 2 + 46)
        let again = try XCTUnwrap(stage.fieldMarked())
        XCTAssertEqual(again.string, "#E93D82")
        again.insertText("#0af", replacementRange: NSRange(location: 0, length: (again.string as NSString).length))
        stage.press("\r", 36)
        EventLoop.wait(0.2)
        XCTAssertEqual(stage.picked.hex, "#00AAFF")
        // A dot tapped above moves the wheel, and what the wheel does next starts from there.
        stage.picked.hex = "#F5D90A"
        EventLoop.wait(0.1)
        let (x, y) = stage.onDisc(1, 0)
        stage.click(x, y)
        XCTAssertEqual(HueColor(HexColor(stage.picked.hex)!).brightness, HueColor(HexColor("#F5D90A")!).brightness, accuracy: 0.01)
    }

    /// The wheel as it stands in a Group's and a label's editor, and with a color too dark for a list.
    func testPicturesOfTheWheel() throws {
        try TestDepth.onlyWhole("it draws the wheel to be looked at")
        for (name, hex, preview) in [("a Group's", "#5E81F4", HITColorPreview.group("Work")), ("a label's", "#E93D82", .label("errands")),
                                     ("too dark for a list", "#241A4D", .group("Night shift"))] {
            let picked = Picked()
            picked.hex = hex
            let page = HostedMacPage(VStack(alignment: .leading, spacing: HITSpacing.l) {
                HITColorDots(selection: Bindable(picked).hex, preview: preview)
                HITColorWheel(selection: Bindable(picked).hex, preview: preview)
            }.padding(HITSpacing.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Theme.surface),
                size: NSSize(width: 420, height: 300))
            let rep = page.picture()
            let image = NSImage(size: rep.size)
            image.addRepresentation(rep)
            let attachment = XCTAttachment(image: image)
            attachment.name = "The wheel, \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            page.close()
        }
    }

    /// The Mac's Group editor as its sheet opens, and with the wheel: all of it in the sheet's own size, nothing to scroll to.
    func testTheWheelFitsTheMacsEditor() throws {
        for (height, opens) in [(EditorRoom.alone, false), (EditorRoom.withWheel, true)] {
            let page = HostedMacPage(ProjectEditorView(project: nil).modelContainer(ModelContainerFactory.preview()), size: NSSize(width: 420, height: height))
            defer { page.close() }
            let scroll = try XCTUnwrap(HostedMacPage.all(page.root).compactMap { $0 as? NSScrollView }.first)
            if opens {
                // The ninth dot: 30 pt each, 12 between them, 16 from the edge; the dots' line is the last of the closed editor.
                let content = try XCTUnwrap(scroll.documentView)
                page.click(content.convert(NSPoint(x: 16 + 8 * 42 + 15, y: content.isFlipped ? content.bounds.height - 16 - 15 : 16 + 15), to: nil))
                EventLoop.wait(0.5)
            }
            let long = try XCTUnwrap(scroll.documentView).frame.height, seen = scroll.contentView.bounds.height - scroll.contentInsets.top
            XCTAssertLessThanOrEqual(long, seen + 1, opens ? "the wheel opened, and fits" : "the editor alone")
            if opens { XCTAssertGreaterThan(long, 300, "the wheel is open") }
            guard TestDepth.isWhole else { continue }
            let rep = page.picture(scroll.documentView) // what is under the header: the glass is drawn by nobody but the screen
            let image = NSImage(size: rep.size)
            image.addRepresentation(rep)
            let attachment = XCTAttachment(image: image)
            attachment.name = opens ? "The Mac's Group editor, the wheel" : "The Mac's Group editor"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// Opening the wheel and looking changes nothing: a color stored in small letters is not written again.
    func testLookingChangesNothing() {
        let picked = Picked()
        picked.hex = "#5e81f4"
        let page = HostedMacPage(Page(picked: picked), size: NSSize(width: 430, height: 260))
        defer { page.close() }
        XCTAssertEqual(picked.hex, "#5e81f4")
    }
    #endif
}
