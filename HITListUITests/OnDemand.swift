import XCTest

/// Screen tests that are no part of a run of the suite unless somebody asks for them (round 44).
enum OnDemand {
    private static let environment = ProcessInfo.processInfo.environment

    /// Pictures for somebody to look at, with nothing in them that could fail. `TEST_RUNNER_HITLIST_SHOTS_DIR=<folder on the Mac>` or
    /// `TEST_RUNNER_HITLIST_SHOTS=<folder>` in xcodebuild's environment, as for the other pictures.
    static func pictures() throws {
        try XCTSkipUnless(environment["HITLIST_SHOTS_DIR"] != nil || environment["HITLIST_SHOTS"] != nil,
                          "pictures, on demand (TEST_RUNNER_HITLIST_SHOTS_DIR=<folder>)")
    }

    /// Scale and measurements: `scripts/test.sh --whole ui`, as `TestDepth` in the other tests.
    static func whole(_ why: String) throws {
        try XCTSkipUnless(environment["HITLIST_WHOLE_TESTS"] == "1", "whole runs only: \(why)")
    }
}
