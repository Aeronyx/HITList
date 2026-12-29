import XCTest

/// Before and after each tap XCTest waits for the app's animations to end. While a context menu is open over the Flipboard no such
/// word ever comes, and it gives up after a minute, at every step: 14 of the 15 minutes of one test, 28 in the whole suite
/// (round 44; what still moves there is not known). `offWhileAMenuIsOpen()`, said just before the long press, leaves out the two waits that
/// lie between that press and the tap that takes something from the menu; the wait for the app's main thread stays in both, every other
/// step waits as ever, and the test waits for what it looks for. The method is XCTest's own: where it has gone, or has changed,
/// nothing is replaced and the tests only take longer.
enum IdleWaits {
    private enum Step { case waitsAsEver, beforeThePress, menuIsOpen }
    nonisolated(unsafe) private static var step = Step.waitsAsEver

    static func offWhileAMenuIsOpen() {
        install
        step = .beforeThePress
    }

    /// Whether this wait is for the animations too, and what comes after it.
    private static func waitsForAnimations(isBeforeAnEvent: Bool) -> Bool {
        switch (step, isBeforeAnEvent) {
        case (.waitsAsEver, _), (.beforeThePress, true): return true
        case (.beforeThePress, false): step = .menuIsOpen; return false
        case (.menuIsOpen, true): step = .waitsAsEver; return false
        case (.menuIsOpen, false): return false
        }
    }

    private static let install: Void = {
        let selector = NSSelectorFromString("waitForQuiescenceIncludingAnimationsIdle:usingActivity:isPreEvent:")
        guard let method = class_getInstanceMethod(NSClassFromString("XCUIApplicationProcess"), selector),
              method_getTypeEncoding(method).map({ String(cString: $0) }) == "v28@0:8B16B20B24" else { return }
        typealias Wait = @convention(c) (AnyObject, Selector, Bool, Bool, Bool) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Wait.self)
        let wait: @convention(block) (AnyObject, Bool, Bool, Bool) -> Void = { process, animations, activity, isBefore in
            let forAnimations = waitsForAnimations(isBeforeAnEvent: isBefore)
            original(process, selector, animations && forAnimations, activity, isBefore)
        }
        method_setImplementation(method, imp_implementationWithBlock(wait))
        XCTestObservationCenter.shared.addTestObserver(Observer.shared)
    }()

    private final class Observer: NSObject, XCTestObservation {
        static let shared = Observer()
        func testCaseDidFinish(_ testCase: XCTestCase) { step = .waitsAsEver }
    }
}
