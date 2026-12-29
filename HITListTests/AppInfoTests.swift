import XCTest
@testable import HITList

final class AppInfoTests: XCTestCase {
    func testVersionLabelReadsLikeTestFlight() {
        XCTAssertEqual(AppInfo.label(version: "0.1.0", build: "6"), "0.1.0 (6)")
    }

    /// Brief 237: without its sentence the system ends an app that asks for the microphone. The one for speech recognition is left out:
    /// `SpeechAnalyzer` asks nothing (`DeviceSpeechTests` runs it in this very app).
    func testTheMicrophoneHasItsSentence() {
        let sentence = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        XCTAssertGreaterThan(sentence?.count ?? 0, 40)
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription"))
    }

    func testBundleCarriesAVersionAndBuild() {
        // The hosted test bundle runs inside HITList.app, so both keys come from project.yml.
        XCTAssertNotEqual(AppInfo.version, "0")
        XCTAssertNotNil(Int(AppInfo.build), "CFBundleVersion must be a plain integer; release.sh bumps it")
        XCTAssertEqual(AppInfo.versionLabel, "\(AppInfo.version) (\(AppInfo.build))")
    }
}
