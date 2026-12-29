import Foundation
import XCTest

/// How deep the tests go (round 44). Every rule is tested on every run; the runs by chance, the grown stores and the waits tried
/// one after the other are as many as show a fault, and all of them with `TEST_RUNNER_HITLIST_WHOLE_TESTS=1` (each night on
/// GitHub, `scripts/test.sh --whole`, and before a release that changes what they are about).
enum TestDepth {
    static let isWhole = ProcessInfo.processInfo.environment["HITLIST_WHOLE_TESTS"] == "1"

    /// `everyday` of something, or `whole`.
    static func of<T>(_ everyday: T, whole: T) -> T { isWhole ? whole : everyday }

    /// For a test that measures or draws, and proves nothing another test does not.
    static func onlyWhole(_ why: String) throws { try XCTSkipUnless(isWhole, "whole runs only: \(why)") }
}
