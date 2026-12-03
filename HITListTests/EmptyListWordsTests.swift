import XCTest
import CloudKit
@testable import HITList

/// Brief 209: what an empty list says. A device still receiving its tasks says so (review item 4); the iPhone's empty
/// screens say what to do first, the Inbox never congratulates a person who has done nothing, a filter never suggests
/// a task that would not match it (review item 7); Browse never calls the Inbox a Group (review item 9).
final class EmptyListWordsTests: XCTestCase {
    typealias Words = EmptyListWords

    // MARK: - The iPhone

    func testTodayOnAnEmptyStoreSaysWhatToDoFirst() {
        let first = Words.phone(.today, storeIsEmpty: true, bringing: false)
        XCTAssertEqual(first.title, "All clear for today")
        XCTAssertEqual(first.detail, "Tap + and type a task, like ‘Call mom tomorrow 5pm’.")
        let later = Words.phone(.today, storeIsEmpty: false, bringing: false)
        XCTAssertEqual(later.title, "All clear for today")
        XCTAssertNil(later.detail, "a person with tasks elsewhere gets the one quiet line")
    }

    func testAFilterNeverSuggestsATaskThatWouldNotMatchIt() {
        for empty in [true, false] {
            XCTAssertEqual(Words.phone(.filter, storeIsEmpty: empty, bringing: false).title, "No task matches this filter.")
            let card = Words.card(.filter, storeIsEmpty: empty, bringing: false)
            XCTAssertEqual(card.detail, "No task matches this filter.")
            XCTAssertFalse((card.detail ?? "").contains("Try:"))
        }
    }

    // MARK: - The Inbox

    func testTheInboxCongratulatesOnlyAPersonWhoEmptiedIt() {
        let nothing = Words.inbox(storeIsEmpty: true, bringing: false)
        XCTAssertEqual(nothing.title, "Nothing here yet")
        XCTAssertFalse(nothing.celebrates, "no check or sparkles over a tray nobody emptied")
        XCTAssertFalse((nothing.detail ?? "").contains("Everything has a home"))
        let emptied = Words.inbox(storeIsEmpty: false, bringing: false)
        XCTAssertEqual(emptied.title, "Inbox zero. Nice.")
        XCTAssertTrue(emptied.celebrates)
        XCTAssertEqual(Words.phone(.inbox, storeIsEmpty: true, bringing: false).title, "Nothing here yet")
        XCTAssertEqual(Words.card(.inbox, storeIsEmpty: true, bringing: false).title, "Nothing here yet")
        XCTAssertEqual(Words.card(.inbox, storeIsEmpty: false, bringing: false).title, "Inbox zero")
    }

    // MARK: - Bringing your tasks from iCloud

    func testAnEmptyTodayInboxOrUpcomingSaysTheTasksAreOnTheirWay() {
        for list in [Words.List.today, .inbox, .upcoming] {
            for empty in [true, false] {
                XCTAssertEqual(Words.phone(list, storeIsEmpty: empty, bringing: true).title,
                               "Bringing your tasks from iCloud. This can take a minute.", "\(list)")
                let card = Words.card(list, storeIsEmpty: empty, bringing: true)
                XCTAssertEqual(card.title, "Bringing your tasks from iCloud")
                XCTAssertEqual(card.detail, "This can take a minute.")
            }
        }
        let inbox = Words.inbox(storeIsEmpty: true, bringing: true)
        XCTAssertEqual(inbox.title, "Bringing your tasks from iCloud")
        XCTAssertEqual(inbox.detail, "This can take a minute.")
        XCTAssertFalse(inbox.celebrates)
    }

    func testOtherListsKeepTheirOwnWordsWhileTasksArrive() {
        XCTAssertEqual(Words.phone(.filter, storeIsEmpty: true, bringing: true).title, "No task matches this filter.")
        XCTAssertEqual(Words.phone(.completed, storeIsEmpty: true, bringing: true).title, "Nothing completed yet")
        XCTAssertEqual(Words.card(.sharedTasks, storeIsEmpty: true, bringing: true).title, "No shared tasks yet")
    }

    // MARK: - When a device is still receiving its tasks

    private func signals(_ change: (inout FirstImportWait.Signals) -> Void = { _ in }) -> FirstImportWait.Signals {
        var signals = FirstImportWait.Signals(cloudKitEnabled: true, account: .available, onEngine: false)
        change(&signals)
        return signals
    }

    func testANewDeviceOnTheMirrorIsBringingUntilItsFirstImportEnds() {
        XCTAssertTrue(FirstImportWait.isBringing(signals()), "signed in, no import on this store yet")
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.mirrorImportEndedThisLaunch = true }),
                       "the first import ended (well or badly): the ordinary words")
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.mirrorImportedBefore = true }),
                       "imported in an earlier launch: never again on this store")
    }

    func testANewDeviceOnTheEngineIsBringingUntilItsFirstFetchEnds() {
        XCTAssertTrue(FirstImportWait.isBringing(signals { $0.onEngine = true; $0.engineStarted = true }))
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.onEngine = true; $0.engineStarted = true
                                                            $0.engineFirstFetchDone = true }))
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.onEngine = true }),
                       "the engine not started yet: nothing is claimed")
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.onEngine = true; $0.engineStarted = true
                                                            $0.mirrorImportedBefore = false; $0.engineFirstFetchDone = true }))
    }

    /// Review 1 of brief 209: the engine opens the store without the mirror, so the mirror's flag is false there.
    func testTheEngineBringsWithoutTheMirrorsFlag() {
        let engine = signals { $0.cloudKitEnabled = false; $0.onEngine = true; $0.engineStarted = true }
        XCTAssertTrue(FirstImportWait.isBringing(engine))
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.cloudKitEnabled = false }),
                       "on the mirror with the mirror off: iCloud is off")
    }

    func testAHeldEngineIsNotBringing() {
        let held = signals { $0.cloudKitEnabled = false; $0.onEngine = true; $0.engineStarted = true; $0.engineHeld = true }
        XCTAssertFalse(FirstImportWait.isBringing(held), "no account, an update needed, a purged zone: nothing is on its way")
    }

    func testOfflineSaysTheOrdinaryWords() {
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.isOnline = false }))
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.onEngine = true; $0.engineStarted = true; $0.isOnline = false }))
        XCTAssertTrue(FirstImportWait.isBringing(signals { $0.isOnline = true }))
        XCTAssertTrue(FirstImportWait.isBringing(signals { $0.isOnline = nil }), "not known yet: not known to be offline")
    }

    func testAStoreThatHoldsTasksIsNotBringing() {
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.storeIsEmpty = false }))
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.onEngine = true; $0.engineStarted = true; $0.storeIsEmpty = false }),
                       "a store that has just moved to the engine starts its memory afresh, with its tasks already here")
    }

    func testICloudOffOrSignedOutSaysTheOrdinaryWords() {
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.cloudKitEnabled = false }))
        for account in [CKAccountStatus.noAccount, .restricted, .couldNotDetermine, .temporarilyUnavailable] {
            XCTAssertFalse(FirstImportWait.isBringing(signals { $0.account = account }), "\(account.rawValue)")
        }
        XCTAssertFalse(FirstImportWait.isBringing(signals { $0.account = nil }), "not known yet: claims nothing")
    }

    // MARK: - Browse (iPhone, iPad)

    #if os(iOS)
    func testBrowseSaysWhatTheInboxHolds() {
        XCTAssertEqual(BrowseView.inboxSubtitle, "Dated tasks, and tasks with no Group")
        XCTAssertFalse(BrowseView.inboxSubtitle.contains("Default"))
    }
    #endif
}

// MARK: - Reviewer of brief 209 (uncommitted): the engine opens the store without the mirror

final class Review209EngineBringingTests: XCTestCase {
    /// On HITList's own engine the container opens with `cloudKitDatabase: .none`, so
    /// `ModelContainerFactory.isCloudKitEnabled` is false on every launch (the mirror's flag); iCloud is in use through
    /// `isOwnEngineEnabled` (as `AccountState.current` reads it). The signals `FirstImportWait.signals` hands the rule
    /// on a new device on the engine, before its first fetch, must still say "bringing".
    func testANewDeviceOnTheEngineSaysBringingAsItsSignalsAreRead() {
        let onTheEngine = FirstImportWait.Signals(cloudKitEnabled: false, account: .available, onEngine: true,
                                                  engineStarted: true, engineFirstFetchDone: false)
        XCTAssertTrue(FirstImportWait.isBringing(onTheEngine),
                      "the engine's first fetch is under way: the empty lists should say the tasks are on their way")
    }
}
