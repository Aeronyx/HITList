import XCTest
import CloudKit
import HITListCore
@testable import HITList

/// Round 45, brief 240: nobody reads "CKErrorDomain", a code or a name of CloudKit's again, anywhere. Every `CKError.Code` has
/// plain words, and every road an error can take to a person's eyes is gone through with all of them.
final class CloudErrorWordsTests: XCTestCase {
    /// Every code there is, and some there are not yet.
    private var codes: [CKError.Code] { (1...60).compactMap(CKError.Code.init(rawValue:)) }

    /// What a person may read: no number, no domain, no name of CloudKit's, no "error".
    private func check(_ words: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(words.isEmpty, what, file: file, line: line)
        XCTAssertNil(words.rangeOfCharacter(from: .decimalDigits), "\(what): \(words)", file: file, line: line)
        for banned in ["CKError", "Domain", "error", "operation couldn", "networkFailure", "Failure", "NSURL", "zone", "record", "token", "(null)"] {
            XCTAssertFalse(words.contains(banned), "\(what): \(words)", file: file, line: line)
        }
    }

    func testEveryCodeHasWordsAPersonCanRead() {
        XCTAssertGreaterThanOrEqual(codes.count, 37, "setup: the codes are gone through")
        for code in codes { check(CloudErrorWords.plain(code), "\(code.rawValue)") }
        // Only what nobody can say more of shares the general sentence.
        for code in codes where code.rawValue <= 37 && code != .internalError {
            XCTAssertNotEqual(CloudErrorWords.plain(code), CloudErrorWords.fallback, "\(code.rawValue) has words of its own")
        }
    }

    /// The bolt, Settings, Check iCloud…, Shared Tasks, the sheet that shares, "Nothing was synced: …".
    @MainActor
    func testNoRoadToAPersonsEyesShowsACode() {
        for code in codes {
            // As CloudKit hands them over: with its own sentence, bridged and not, and under another error.
            let bare = NSError(domain: CKErrorDomain, code: code.rawValue)
            let errors: [(String, any Error)] = [
                ("bare", bare), ("typed", CKError(code)),
                ("under another", NSError(domain: NSCocoaErrorDomain, code: 134_410, userInfo: [NSUnderlyingErrorKey: bare])),
                ("partial", NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [CKPartialErrorsByItemIDKey: ["a": bare]])),
            ]
            for (how, error) in errors {
                let what = "\(code.rawValue), \(how)"
                check(SyncState.shortReason(for: error), "reason \(what)")
                check(SyncEngineWords.error(error), "settings \(what)")
                check(SyncNowRows.words(error), "sync now \(what)")
                check(SharedTasksSync.describe(error), "shared \(what)")
                check(SharedTasksSync.describe(error, scope: .joined), "shared, joined \(what)")
                let trouble = CloudKitTransportRules.trouble(for: error)
                check(trouble.words, "trouble \(what)")
                for since in [TimeInterval(0), 3600] {
                    let now = Date()
                    let status = SyncStatus(state: .idle, firstFetchDone: true, lastFetchEnded: now, trouble: trouble)
                    let state = SyncEngineMarks.state(status: status, account: .available, isOnline: true, errorSince: now.addingTimeInterval(-since), now: now)
                    check(state.summary(now: now), "bolt \(what)")
                    check(SyncHealth(account: .signedIn, sync: state, waiting: false, lastSynced: nil).line(now: now), "status line \(what)")
                    XCTAssertEqual(SettingsPageRow.subtitle(for: .iCloud, sync: state, stuck: false).text.contains("Domain"), false)
                }
            }
        }
    }

    /// Core Data's mirror and the system's own errors, on the earlier sync.
    func testTheSystemsOwnSentencesAreShownOnlyWhenTheyAreOnes() {
        for error in [NSError(domain: NSCocoaErrorDomain, code: 134_060), NSError(domain: "CKInternalErrorDomain", code: 1011),
                      NSError(domain: NSPOSIXErrorDomain, code: 57), URLError(.timedOut) as NSError, NSError(domain: "HITList", code: 3)] {
            check(SyncState.shortReason(for: error), "\(error.domain) \(error.code)")
        }
        // A system error that has a description of its own, and it says as little.
        struct Theirs: LocalizedError { var errorDescription: String? { "The operation couldn’t be completed. (SwiftData.SwiftDataError error 1.)" } }
        XCTAssertEqual(SyncState.shortReason(for: Theirs()), SyncState.unknownReason)
        XCTAssertTrue(CloudErrorWords.isReadable("Something broke"))
        XCTAssertFalse(CloudErrorWords.isReadable("The operation couldn’t be completed. (X error 4.)"))
    }

    /// HITList's own errors keep the sentence they were given.
    func testOurOwnErrorsKeepTheirWords() {
        XCTAssertEqual(SyncEngineWords.error(SyncEngineHost.BackupFailed(words: "x")), "No backup could be written, so nothing was removed from this device.")
        XCTAssertEqual(SyncEngineWords.error(SyncTrouble(.other, "iCloud is busy, will retry", detail: "zoneBusy")), "iCloud is busy, will retry")
        XCTAssertEqual(SyncNowRows.words(SyncTrouble(.network, "Can't reach iCloud")), "Still no answer from iCloud. HITList keeps trying.")
    }

    func testWhatLiesUnderAnErrorIsNamedForTheLogWithoutItsWords() {
        let url = NSError(domain: NSURLErrorDomain, code: -1001, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://example.com/a", NSLocalizedDescriptionKey: "secret"])
        let several = NSError(domain: CKErrorDomain, code: 4, userInfo: [NSMultipleUnderlyingErrorsKey: [url]])
        XCTAssertEqual(CloudErrorWords.causes(of: several), "networkFailure ← NSURLErrorDomain -1001")
        XCTAssertEqual(CloudErrorWords.causes(of: CKError(.zoneBusy)), "zoneBusy")
        // One that goes round in a circle, or down without end, has an end here.
        var deep = NSError(domain: "D", code: 0)
        for n in 1..<30 { deep = NSError(domain: "D", code: n, userInfo: [NSUnderlyingErrorKey: deep]) }
        XCTAssertEqual(CloudErrorWords.causes(of: deep).components(separatedBy: " ← ").count, 5)
    }
}
