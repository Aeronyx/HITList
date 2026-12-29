#if os(iOS)
import XCTest
@testable import HITList

/// Brief 236, item 1: a background refresh asks for the next one before anything that takes time, plans the reminders and
/// the badge whatever came, and keeps when it ended.
@MainActor
final class WidgetRefreshTests: XCTestCase {
    private var steps: [String] = []

    private func recorded(hear: @escaping @MainActor () async -> String) -> WidgetRefresh.Steps {
        WidgetRefresh.Steps(askForTheNext: { self.steps.append("next") },
                            hear: { self.steps.append("hear"); return await hear() },
                            settle: { self.steps.append("settle") },
                            planReminders: { self.steps.append("reminders") },
                            ended: { _, heard in self.steps.append("ended: \(heard)") })
    }

    func testTheNextRefreshIsAskedForFirstAndTheRemindersPlannedWhenNothingCame() async {
        await WidgetRefresh.run(recorded { "nothing" })
        XCTAssertEqual(steps, ["next", "hear", "settle", "reminders", "ended: nothing"])
    }

    /// iOS cuts a run short by suspending the app where it stands: whatever stood after the wait never came to pass. The
    /// next refresh has been asked for by then.
    func testARunCutShortWhileItWaitsHasAskedForTheNext() async {
        let waiting = expectation(description: "it waits for iCloud")
        var goOn: CheckedContinuation<String, Never>?
        let run = Task { @MainActor in
            await WidgetRefresh.run(recorded {
                await withCheckedContinuation { goOn = $0; waiting.fulfill() }
            })
        }
        await fulfillment(of: [waiting], timeout: 5)
        XCTAssertEqual(steps, ["next", "hear"])
        goOn?.resume(returning: "late")
        await run.value
    }

    func testTheLastRunIsKept() throws {
        let name = "WidgetRefreshTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertNil(WidgetRefresh.LastRun.read(from: defaults))
        XCTAssertEqual(SyncDetails.refreshWords(nil), "never")
        let run = WidgetRefresh.LastRun(ended: Date(timeIntervalSinceReferenceDate: 820_000_000), took: 4)
        run.keep(in: defaults)
        XCTAssertEqual(WidgetRefresh.LastRun.read(from: defaults), run)
        XCTAssertTrue(SyncDetails.refreshWords(run).hasSuffix(", took \(SyncLogFormat.duration(4))"), SyncDetails.refreshWords(run))
    }

    /// What iOS reads before it shows Background App Refresh and Live Activities on HITList's page, and before it runs the
    /// refresh at all.
    func testTheAppDeclaresWhatIOSAsksFor() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(Set(info["UIBackgroundModes"] as? [String] ?? []), ["remote-notification", "fetch"])
        XCTAssertEqual(info["BGTaskSchedulerPermittedIdentifiers"] as? [String], [WidgetRefresh.identifier])
        XCTAssertEqual(info["NSSupportsLiveActivities"] as? Bool, true)
    }
}
#endif
