import XCTest
import SwiftUI
#if os(macOS)
import AppKit
@testable import HITList

/// Review of brief 219: a list's toast (`completionToast`), sent away while the next completion lands. The same file runs on
/// the released 0.9.23, to say what is new.
@MainActor
final class Rev219ListToastTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    @Observable final class Model {
        var message: String?
        var undone = 0
        var dismissed = 0
    }

    private struct Probe: View {
        let model: Model
        var body: some View {
            Color.black.frame(width: 640, height: 420)
                .completionToast(model.message, onUndo: { model.undone += 1; model.message = nil },
                                 onDismiss: { model.dismissed += 1; withAnimation(HITMotion.exit) { model.message = nil } })
        }
    }

    /// How much accent blue ("Undo") is in the bottom 90 points, whole and by where it is.
    private func blue(_ host: NSView, _ name: String) throws -> (count: Int, middle: CGFloat) {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        var found = 0, sum = 0
        let scale = CGFloat(rep.pixelsHigh) / host.bounds.height
        for y in (rep.pixelsHigh - Int(90 * scale))..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.blueComponent > 0.75, c.blueComponent - c.redComponent > 0.3 { found += 1; sum += x }
            }
        }
        return (found, found == 0 ? 0 : CGFloat(sum) / CGFloat(found) / scale)
    }

    func testAListsNextToastIsSeenAfterOneWasSentAway() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Probe(model: model).environment(popouts))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        window.contentView = host
        window.orderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        spin(0.3)
        for wait in [0.0, 0.1, 0.3] {
            model.message = "Completed ‘One’"
            spin(0.6)
            let usual = try blue(host, "219 list toast")
            XCTAssertGreaterThan(usual.count, 30)
            // A click and drag from the word Undo, out to the right.
            let point = NSPoint(x: usual.middle, y: 16 + 24)
            func send(_ type: NSEvent.EventType, _ x: CGFloat) {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: point.y), modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            }
            let gone = model.dismissed
            send(.leftMouseDown, point.x); spin(0.015)
            for step in 1...6 { send(.leftMouseDragged, point.x - CGFloat(step) * 20); spin(0.015) }
            send(.leftMouseUp, point.x - 120)
            spin(max(wait, 0.001))
            XCTAssertEqual(model.dismissed, gone + 1, "sent away")
            model.message = "Completed ‘Two’"
            spin(0.7)
            let seen = try blue(host, "219 list toast after \(Int(wait * 1000)) ms")
            XCTAssertGreaterThan(seen.count, usual.count / 2, "\(wait) s after one was sent away, the next one's Undo can be seen")
            model.message = nil
            spin(0.8)
        }
    }
}
#endif
