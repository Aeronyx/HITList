import XCTest
import CloudKit
import ImageIO
import UniformTypeIdentifiers
import HITListCore
@testable import HITList

/// Brief 199: Shared Tasks before two strangers use it. What a person is never told, mended and proved with the store's
/// own in-memory values and the sync layer's rules: a refused save is kept and shown until a later save of it succeeds;
/// a new shared task goes where the other person sees it; an invitation is for the people named; leaving takes your
/// name with you; signed out says "sign in"; a deleted list doesn't come back; an account change keeps what was never
/// sent. Nothing here touches CloudKit, the app group's defaults or the task store.
@MainActor
final class SharedStrangersTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_793_000_000)
    private var changes: [SharedTasksStore.Change] = []
    private let me = "_me000000000000000000000000000000"
    private let sam = "_sam00000000000000000000000000000"
    private let kim = "_kim00000000000000000000000000000"

    private func makeStore(me: String? = nil) -> SharedTasksStore {
        let store = SharedTasksStore(persistence: .memory, clock: { [unowned self] in now })
        store.onChanges = { [unowned self] in changes += $0 }
        if let me { store.setMe(me) }
        changes = []
        return store
    }

    private func at(_ seconds: TimeInterval) -> Date { SharedClock.stamp(now.addingTimeInterval(seconds)) }

    /// Sam's list, joined by me, as fetched: Sam, me, and (by default) nobody else.
    private func joinedList(in store: SharedTasksStore, owner: String? = nil) -> UUID {
        let owner = owner ?? sam
        let id = UUID()
        store.applyServerList(SharedListFields(title: Stamped("Shared Tasks", at: at(0)), colorHex: Stamped("#5E81F4", at: at(0)), createdAt: at(0)),
                              systemFields: Data([1]), listID: id, scope: .joined, ownerName: owner)
        store.applyShare(SharedShareInfo(participants: [
            SharedParticipant(userID: owner, name: "Sam Jones", contact: nil, role: .owner, status: .accepted, canWrite: true, isCurrentUser: false),
            SharedParticipant(userID: me, name: "George T", contact: nil, role: .participant, status: .accepted, canWrite: true, isCurrentUser: true),
        ], url: nil, archive: nil), listID: id, scope: .joined, ownerName: owner)
        changes = []
        return id
    }

    private func parse(_ text: String) -> QuickAddResult {
        QuickAddParser(now: now, knownProjects: [SharedTasksGroup.name]).parse(text)
    }

    // MARK: - 2. A new shared task goes where the other person will see it

    func testAListWithOtherPeopleIsPreferredOverOnlyYou() throws {
        let store = makeStore(me: me)
        let mine = try store.createList(title: "Shared Tasks")
        try store.addTask(to: mine.id, title: "Before I was invited")
        XCTAssertEqual(store.lastUsedListID, mine.id, "my own set was the last one used")
        let sams = joinedList(in: store)
        let rows = SharedRows(store: { store })
        XCTAssertEqual(try rows.listForNewTask().id, sams, "a set with other people wins over one only I see")
        XCTAssertEqual(try TaskActions.createShared(from: parse("Milk #Shared"), notes: "", subtasks: [], in: rows).listID, sams)
    }

    func testNoListIsMadeForANewTaskBeforeTheFirstFetch() {
        let store = makeStore(me: me)
        let rows = SharedRows(store: { store })
        XCTAssertThrowsError(try TaskActions.createShared(from: parse("Milk #Shared"), notes: "", subtasks: [], in: rows)) { error in
            XCTAssertEqual(error.localizedDescription, "Shared Tasks is still looking for your shared tasks in iCloud. Try again in a moment.")
        }
        XCTAssertTrue(store.lists.isEmpty, "a second device makes no list of its own before it knows which exist")
    }

    // MARK: - 6. Signed out says "sign in"

    func testSignedOutQuickAddSaysSignIn() {
        let store = makeStore()
        store.accountMissing = true
        let rows = SharedRows(store: { store })
        XCTAssertThrowsError(try TaskActions.createShared(from: parse("Milk #Shared"), notes: "", subtasks: [], in: rows)) { error in
            XCTAssertEqual(error.localizedDescription, "Sign in to iCloud to use Shared Tasks.")
        }
        XCTAssertThrowsError(try store.createList(title: "Shared Tasks")) { error in
            XCTAssertEqual(error as? SharedTasksStore.StoreError, .noAccount)
        }
    }

    // MARK: - 4. An invitation is for the people named

    func testAnInvitationIsForThePeopleNamedOnly() {
        XCTAssertEqual(SharedListInvite.options.allowedParticipantAccessOptions, .specifiedRecipientsOnly,
                       "a forwarded link lets nobody else in")
        XCTAssertEqual(SharedListInvite.options.allowedParticipantPermissionOptions, .readWrite)
    }

    // MARK: - 8. An account change doesn't wipe a change that was never sent

    func testAnotherAccountDoesNotSeeMyUnsentChangesAndTheyComeBackWithMe() throws {
        let store = makeStore(me: me)
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Moved from my own list")
        store.setMe(kim)
        XCTAssertTrue(store.lists.isEmpty, "the next account sees none of mine")
        store.setMe(me)
        XCTAssertEqual(store.list(list.id)?.task(task.id)?.title.value, "Moved from my own list", "back, with the change never sent")
    }

    func testSigningOutKeepsUnsentChangesAside() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let task = try store.addTask(to: sams, title: "Bread")
        store.forgetAll()
        XCTAssertTrue(store.lists.isEmpty, "signed out: nothing shows")
        XCTAssertNil(store.me)
        store.setMe(me)
        XCTAssertNotNil(store.list(sams)?.task(task.id), "signed in again: the task that never reached iCloud is back")
    }

    func testWhatComesBackIsSentAgainAndWhatWasSentIsNotKept() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let synced = joinedList(in: store, owner: kim)
        let task = try store.addTask(to: sams, title: "Bread")
        store.accountChanged(to: kim)
        XCTAssertEqual(store.state.aside?.map(\.me), [me])
        XCTAssertEqual(store.state.aside?.first?.lists.map(\.id), [sams], "a list with nothing unsent isn't kept: iCloud has it")
        XCTAssertTrue(store.unsent.isEmpty, "the other account has nothing of mine to send")
        changes = []
        store.resendUnsent()
        XCTAssertTrue(changes.isEmpty, "nothing of mine is sent as Kim")

        store.accountChanged(to: me)
        XCTAssertNil(store.list(synced), "Kim's list came from iCloud and comes back from it")
        XCTAssertNil(store.state.aside)
        changes = []
        store.resendUnsent()
        let ref = store.ref(try XCTUnwrap(store.list(sams)), SharedTasksSchema.taskRecordName(for: task.id))
        XCTAssertEqual(changes, [.saveRecord(ref)], "the change that never reached iCloud goes again")
    }

    func testAnAccountWithNothingUnsentKeepsNothingAside() throws {
        let store = makeStore(me: me)
        let list = try store.createList(title: "Shared Tasks")
        for name in [SharedTasksSchema.listRecordName, SharedTasksSchema.memberRecordName(for: me)] {
            let ref = store.ref(list, name)
            _ = store.valueToSend(for: ref)
            store.applySaved(recordName: name, listID: list.id, systemFields: Data([1]))
        }
        XCTAssertTrue(store.unsent.isEmpty)
        store.accountChanged(to: nil)
        XCTAssertNil(store.state.aside)
    }

    // MARK: - 1. A save that fails is neither lost nor hidden

    func testEveryLocalChangeIsUnsentUntilICloudConfirmsIt() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let task = try store.addTask(to: sams, title: "Bread")
        let ref = store.ref(try XCTUnwrap(store.list(sams)), SharedTasksSchema.taskRecordName(for: task.id))
        XCTAssertEqual(store.unsent.map(\.recordName), [ref.recordName])
        _ = store.valueToSend(for: ref)
        store.applySaved(recordName: ref.recordName, listID: sams, systemFields: Data([2]))
        XCTAssertTrue(store.unsent.isEmpty)
    }

    func testARefusedSaveIsKeptSaysWhyAndGoesAgainUntilALaterSaveSucceeds() throws {
        let store = makeStore(me: me)
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Book the cabin")
        let ref = store.ref(list, SharedTasksSchema.taskRecordName(for: task.id))
        _ = store.valueToSend(for: ref)
        XCTAssertEqual(SharedTasksSync.step(for: .quotaExceeded, scope: .owned, listNeverSaved: true), .park(.storageFull))
        store.noteSendFailed(listID: list.id, recordName: ref.recordName, kind: .save, problem: .storageFull)

        let rows = SharedRows(store: { store })
        XCTAssertEqual(rows.row(task.id)?.sendProblem, .storageFull, "its row says so")
        XCTAssertEqual(store.refusedChanges(in: list.id).count, 1)
        XCTAssertEqual(SharedSendProblem.setLine(store.refusedChanges(in: list.id), isOwner: true, ownerName: "George"),
                       "Your iCloud storage is full, so 1 change here isn't in iCloud and the others don't see it. Make room in Settings, then try again.")

        changes = []
        store.resendUnsent()
        XCTAssertEqual(changes.first, .saveZone(list.id), "a list that never reached iCloud gets its zone first")
        XCTAssertTrue(changes.contains(.saveRecord(ref)), "the refused save goes again")

        // An edit while it waits keeps the line: it goes when the save succeeds, not before.
        try store.setTitle("Book the lake cabin", task: task.id, in: list.id)
        XCTAssertEqual(rows.row(task.id)?.sendProblem, .storageFull)
        _ = store.valueToSend(for: ref)
        store.applySaved(recordName: ref.recordName, listID: list.id, systemFields: Data([3]))
        XCTAssertNil(rows.row(task.id)?.sendProblem, "a later save of it succeeded")
        XCTAssertTrue(store.refusedChanges(in: list.id).isEmpty)
    }

    func testASaveConfirmedForAnOlderVersionKeepsTheNewerOneUnsent() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let task = try store.addTask(to: sams, title: "Bread")
        let ref = store.ref(try XCTUnwrap(store.list(sams)), SharedTasksSchema.taskRecordName(for: task.id))
        _ = store.valueToSend(for: ref) // the first version leaves
        try store.setTitle("Rye bread", task: task.id, in: sams) // a newer one is made while it is on its way
        changes = []
        store.applySaved(recordName: ref.recordName, listID: sams, systemFields: Data([2]))
        XCTAssertEqual(store.unsent.map(\.recordName), [ref.recordName], "the newer version isn't in iCloud yet")
        XCTAssertEqual(changes, [.saveRecord(ref)], "and it is sent")
        _ = store.valueToSend(for: ref)
        store.applySaved(recordName: ref.recordName, listID: sams, systemFields: Data([3]))
        XCTAssertTrue(store.unsent.isEmpty)
    }

    func testAFetchedCopyHoldingEverythingSettlesTheChange() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let task = try store.addTask(to: sams, title: "Bread")
        var server = try XCTUnwrap(store.list(sams)?.task(task.id))
        server.systemFields = Data([4])
        XCTAssertFalse(store.applyServerTask(server, listID: sams, scope: .joined, ownerName: sam))
        XCTAssertTrue(store.unsent.isEmpty, "iCloud's copy has all of it")
    }

    func testARefusedDeleteIsKeptAndSentAgain() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let task = try store.addTask(to: sams, title: "Bread")
        try store.deleteTask(task.id, in: sams)
        let ref = store.ref(try XCTUnwrap(store.list(sams)), SharedTasksSchema.taskRecordName(for: task.id))
        store.noteSendFailed(listID: sams, recordName: ref.recordName, kind: .delete, problem: .notAllowed)
        XCTAssertEqual(SharedSendProblem.setLine(store.refusedChanges(in: sams), isOwner: false, ownerName: "Sam"),
                       "You can't change these tasks any more, so 1 change here isn't in iCloud.")
        changes = []
        store.resendUnsent()
        XCTAssertEqual(changes, [.deleteRecord(ref)])
        store.applyDeletionConfirmed(recordName: ref.recordName, listID: sams)
        XCTAssertTrue(store.unsent.isEmpty)
        XCTAssertTrue(store.list(sams)?.deletedTaskIDs.isEmpty == true)
    }

    func testTheStorageSentenceIsWordedForWhoeverReadsIt() {
        let refused = [SharedUnsentChange(listID: UUID(), recordName: "task-x", kind: .save, problem: .storageFull),
                       SharedUnsentChange(listID: UUID(), recordName: "task-y", kind: .save, problem: .refused(code: 15))]
        XCTAssertEqual(SharedSendProblem.setLine(refused, isOwner: false, ownerName: "Sam"),
                       "Sam's iCloud storage is full, so 2 changes here aren't in iCloud and the others don't see them. They'll go once Sam makes room.")
        XCTAssertEqual(SharedSendProblem.storageFull.taskLine(isOwner: true, ownerName: "George"),
                       "Your iCloud storage is full, so this change isn't in iCloud and the others don't see it.")
        XCTAssertEqual(SharedSendProblem.storageFull.taskLine(isOwner: false, ownerName: "Sam"),
                       "Sam's iCloud storage is full, so this change isn't in iCloud and the others don't see it.")
        XCTAssertEqual(SharedSendProblem.setLine(Array(refused.prefix(1)), isOwner: true, ownerName: "George", hasOthers: false),
                       "Your iCloud storage is full, so 1 change here isn't in iCloud. Make room in Settings, then try again.",
                       "a set nobody else is in yet doesn't speak of others")
        XCTAssertTrue(SharedTasksSync.describe(CKError(.quotaExceeded), scope: .owned).hasPrefix("Your iCloud storage is full"))
        XCTAssertTrue(SharedTasksSync.describe(CKError(.quotaExceeded), scope: .joined).hasPrefix("The owner's iCloud storage is full"))
    }

    func testWhatTheEngineRetriesIsLeftToItAndTheRestIsOurs() {
        for code in [CKError.Code.networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited,
                     .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled] {
            XCTAssertEqual(SharedTasksSync.step(for: code, scope: .joined, listNeverSaved: false), .leaveToEngine, "\(code)")
        }
        XCTAssertEqual(SharedTasksSync.step(for: .serverRecordChanged, scope: .owned, listNeverSaved: false), .merge)
        XCTAssertEqual(SharedTasksSync.step(for: .unknownItem, scope: .owned, listNeverSaved: false), .missingOnServer)
        XCTAssertEqual(SharedTasksSync.step(for: .batchRequestFailed, scope: .owned, listNeverSaved: false), .sendAgainNow)
        XCTAssertEqual(SharedTasksSync.step(for: .quotaExceeded, scope: .joined, listNeverSaved: false), .park(.storageFull))
        XCTAssertEqual(SharedTasksSync.step(for: .permissionFailure, scope: .joined, listNeverSaved: false), .park(.notAllowed))
        XCTAssertEqual(SharedTasksSync.step(for: .serverRejectedRequest, scope: .owned, listNeverSaved: false),
                       .park(.refused(code: CKError.Code.serverRejectedRequest.rawValue)), "a schema missing in Production")
        XCTAssertEqual(SharedTasksSync.step(for: .invalidArguments, scope: .owned, listNeverSaved: false),
                       .park(.refused(code: CKError.Code.invalidArguments.rawValue)))
    }

    // MARK: - 2 (continued)

    func testJoiningMakesTheJoinedListWhereNewTasksGo() throws {
        let store = makeStore(me: me)
        let sams = joinedList(in: store)
        let kims = joinedList(in: store, owner: kim)
        let rows = SharedRows(store: { store })
        store.useList(sams)
        XCTAssertEqual(try rows.listForNewTask().id, sams)
        store.useList(kims)
        XCTAssertEqual(try rows.listForNewTask().id, kims, "the list joined last")
    }

    func testOnceFetchedTheFirstSharedTaskMakesItsList() throws {
        let store = makeStore(me: me)
        XCTAssertFalse(store.hasFetchedOnce)
        store.markFetched(.owned)
        XCTAssertFalse(store.hasFetchedOnce, "both databases")
        store.markFetched(.joined)
        XCTAssertTrue(store.hasFetchedOnce)
        let rows = SharedRows(store: { store })
        XCTAssertEqual(try TaskActions.createShared(from: parse("Milk #Shared"), notes: "", subtasks: [], in: rows).listTitle, "Shared Tasks")
        store.accountChanged(to: kim)
        XCTAssertFalse(store.hasFetchedOnce, "another account fetches its own first")
    }

    // MARK: - 3. The second device is told

    func testTheOffScreenAndTheInvitationSayItIsSwitchedOnPerDevice() {
        XCTAssertTrue(SharedTasksOff.perDevice.contains("device by device"))
        XCTAssertTrue(SharedInvitationCard.perDeviceSentence(isOn: false).contains("On your other devices"))
        XCTAssertTrue(SharedInvitationCard.perDeviceSentence(isOn: true).contains("on your other devices"))
    }

    // MARK: - 5. Leaving takes your name and picture with you

    func testLeavingSendsWhatIsWaitingThenDeletesMyMemberRecordThenTheShare() async throws {
        let store = makeStore(me: me)
        let sams = try XCTUnwrap(store.list(joinedList(in: store)))
        var steps: [String] = []
        try await SharedTasksCenter.leave(sams, me: me, send: { steps.append("send") },
                                          delete: { steps.append($0.recordName) }, deleteZone: { _ in XCTFail("the share went") })
        XCTAssertEqual(steps, ["send", "member-\(me)", SharedTasksSchema.zoneWideShareRecordName],
                       "a completion made just before Leave reaches the others first")
    }

    func testIfWhatIsWaitingCantBeSentNothingIsLeft() async throws {
        let store = makeStore(me: me)
        let sams = try XCTUnwrap(store.list(joinedList(in: store)))
        var deleted: [CKRecord.ID] = []
        do {
            try await SharedTasksCenter.leave(sams, me: me, send: { throw CKError(.networkUnavailable) },
                                              delete: { deleted.append($0) }, deleteZone: { _ in })
            XCTFail("offline, leaving stops")
        } catch {
            XCTAssertEqual((error as? CKError)?.code, .networkUnavailable)
        }
        XCTAssertTrue(deleted.isEmpty, "nothing is deleted before what was waiting has gone")
    }

    func testIfMyNameCantBeTakenOffNothingIsLeft() async throws {
        let store = makeStore(me: me)
        let sams = try XCTUnwrap(store.list(joinedList(in: store)))
        var deleted: [CKRecord.ID] = []
        do {
            try await SharedTasksCenter.leave(sams, me: me, send: {}, delete: { id in
                if id.recordName.hasPrefix("member-") { throw CKError(.networkUnavailable) }
                deleted.append(id)
            }, deleteZone: { _ in })
            XCTFail("offline, leaving stops")
        } catch {
            XCTAssertEqual((error as? CKError)?.code, .networkUnavailable)
        }
        XCTAssertTrue(deleted.isEmpty, "the share stays until my name has gone")
    }

    func testAShareIMayNotDeleteIsLeftByItsZone() async throws {
        let store = makeStore(me: me)
        let sams = try XCTUnwrap(store.list(joinedList(in: store)))
        var zones: [CKRecordZone.ID] = []
        try await SharedTasksCenter.leave(sams, me: me, send: {}, delete: { id in
            if id.recordName == SharedTasksSchema.zoneWideShareRecordName { throw CKError(.permissionFailure) }
        }, deleteZone: { zones.append($0) })
        XCTAssertEqual(zones, [SharedTasksRecords.zoneID(of: sams)])
    }

    // MARK: - Round 1 of the review: a first opening offline connects again (mend 2)

    func testSharingTryAgainAndComingBackConnectAgainUntilReady() {
        XCTAssertEqual(SharedTasksCenter.refreshStep(phase: .connecting, running: true), .connect,
                       "opened offline the first time: not \"Looking…\" until a relaunch")
        XCTAssertEqual(SharedTasksCenter.refreshStep(phase: .noAccount, running: true), .connect, "signed in since")
        XCTAssertEqual(SharedTasksCenter.refreshStep(phase: .ready, running: true), .fetch)
        XCTAssertEqual(SharedTasksCenter.refreshStep(phase: .ready, running: false), .nothing, "off, or the Debug sample")
        XCTAssertEqual(SharedTasksCenter.refreshStep(phase: .connecting, running: false), .nothing)
    }

    // MARK: - 6 (continued)

    func testTheAccountStatusSaysWhatToDo() {
        XCTAssertTrue(SharedTasksAccount(.noAccount).isMissing)
        XCTAssertEqual(SharedTasksAccount(.noAccount).sentence, "Sign in to iCloud to use Shared Tasks.")
        XCTAssertTrue(SharedTasksAccount(.restricted).isMissing)
        XCTAssertFalse(SharedTasksAccount(.temporarilyUnavailable).isMissing, "signed in, not ready: keep everything and wait")
        XCTAssertFalse(SharedTasksAccount(.couldNotDetermine).isMissing)
        XCTAssertNil(SharedTasksAccount(.available).sentence)
    }

    // MARK: - 9. An invitation always asks before it joins (security review, item 10)

    func testAnInvitationOpenedWhileOnWaitsForJoin() async throws {
        let suite = "SharedStrangersTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = SharedTasksCenter(defaults: defaults, storeName: "HITList-test.store", isTesting: true)
        center.setOn(true)
        XCTAssertTrue(center.isOn)
        center.receive(SharedTasksCenter.Invitation(sampleTitle: "Shared Tasks", ownerName: "Sam Rivera"))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(center.joinsStarted, 0, "no join was attempted before Join")
        XCTAssertEqual(center.pendingInvitation?.title, "Shared Tasks", "it waits for Join, on as off")
        XCTAssertEqual(center.pendingInvitation?.ownerName, "Sam Rivera")
        XCTAssertNil(center.store, "nothing was joined: no name or picture went anywhere")
    }

    // MARK: - Round 1 of the review: someone already in the list, and the owner, aren't asked again (mend 1)

    func testOnlySomeoneNotYetInTheListIsAsked() {
        XCTAssertTrue(SharedTasksCenter.asksBeforeJoining(status: .pending, role: .privateUser))
        XCTAssertTrue(SharedTasksCenter.asksBeforeJoining(status: .unknown, role: .publicUser))
        XCTAssertFalse(SharedTasksCenter.asksBeforeJoining(status: .accepted, role: .privateUser),
                       "opening the link again from Messages goes back to the list")
        XCTAssertFalse(SharedTasksCenter.asksBeforeJoining(status: .unknown, role: .owner),
                       "the owner never reads their own name as the inviter")
    }

    func testOpeningTheLinkAgainGoesToTheListWithoutAsking() async throws {
        let suite = "SharedStrangersTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = SharedTasksCenter(defaults: defaults, storeName: "HITList-test.store", isTesting: true)
        center.setOn(true)
        center.receive(SharedTasksCenter.Invitation(sampleTitle: "Shared Tasks", ownerName: "Sam Rivera", isAlreadyIn: true))
        for _ in 0..<50 where center.joinsStarted == 0 { await Task.yield() }
        XCTAssertEqual(center.joinsStarted, 1, "already in it: it opens, as before this build, without the question")
    }

    // MARK: - 10. A member's picture is refused above a sane size before it is decoded (security review, item 10)

    private func pictureFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SharedStrangersTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func picture(width: Int, height: Int, type: UTType = .png) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in stride(from: 0, to: width, by: max(1, width / 16)) {
            context.setFillColor(red: CGFloat(x % 255) / 255, green: 0.4, blue: CGFloat((x * 7) % 255) / 255, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: max(1, width / 16), height: height))
        }
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testThePictureHITListWritesIsWellWithinTheLimits() throws {
        // A big photo as a profile picture: what goes into the member record is a small JPEG.
        let photo = try picture(width: 4_000, height: 3_000, type: .jpeg)
        let sent = SharedTasksRecords.smallAvatar(photo)
        XCTAssertEqual(SharedTasksRecords.acceptableAvatar(sent), sent)
        XCTAssertLessThanOrEqual(sent.count * 8, SharedTasksRecords.maxAvatarBytes, "eight times under the size limit")
        XCTAssertLessThanOrEqual(SharedTasksRecords.avatarPixels * 8, SharedTasksRecords.maxAvatarSide)
        let url = try pictureFolder().appending(path: "sent.jpg")
        try sent.write(to: url)
        XCTAssertEqual(SharedTasksRecords.avatarData(at: url), sent, "the others read it")
    }

    func testAPictureWiderThanTheLimitIsRefusedFromItsHeader() throws {
        let wide = try picture(width: SharedTasksRecords.maxAvatarSide + 1, height: 1)
        XCTAssertLessThan(wide.count, SharedTasksRecords.maxAvatarBytes, "small on disk, huge to decode")
        let url = try pictureFolder().appending(path: "wide.png")
        try wide.write(to: url)
        XCTAssertNil(SharedTasksRecords.avatarData(at: url))
        XCTAssertNil(SharedTasksRecords.acceptableAvatar(wide), "and never sent")
    }

    /// Round 1 of the review (mend 4): the side is read from the image a viewer draws, the file's primary image, not
    /// the first one. A HEIC with a small first image and a huge primary one is refused.
    func testThePrimaryImageIsTheOneMeasured() throws {
        func image(_ width: Int, _ height: Int) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return try XCTUnwrap(context.makeImage())
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 2, nil) else {
            throw XCTSkip("this system writes no HEIC")
        }
        CGImageDestinationAddImage(destination, try image(64, 64), nil)
        CGImageDestinationAddImage(destination, try image(SharedTasksRecords.maxAvatarSide * 2, 64),
                                   [kCGImagePropertyPrimaryImage: true] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data, nil), CGImageSourceGetCount(source) == 2,
              CGImageSourceGetPrimaryImageIndex(source) == 1 else {
            throw XCTSkip("this system can't write a HEIC whose primary image isn't its first")
        }
        XCTAssertLessThan((data as Data).count, SharedTasksRecords.maxAvatarBytes)
        XCTAssertNil(SharedTasksRecords.acceptableAvatar(data as Data), "the primary image is over the side limit")
        let url = try pictureFolder().appending(path: "two.heic")
        try (data as Data).write(to: url)
        XCTAssertNil(SharedTasksRecords.avatarData(at: url))
    }

    func testAFileLargerThanTheLimitOrNoPictureIsRefused() throws {
        let folder = try pictureFolder()
        let big = folder.appending(path: "big.jpg")
        try Data(count: SharedTasksRecords.maxAvatarBytes + 1).write(to: big)
        XCTAssertNil(SharedTasksRecords.avatarData(at: big))
        let words = folder.appending(path: "words.jpg")
        try Data("not a picture".utf8).write(to: words)
        XCTAssertNil(SharedTasksRecords.avatarData(at: words))
    }

    func testAMemberRecordWithARefusedPictureReadsAsNoPicture() throws {
        let url = try pictureFolder().appending(path: "wide.png")
        try picture(width: SharedTasksRecords.maxAvatarSide * 2, height: 2).write(to: url)
        let list = SharedList(id: UUID(), scope: .joined, ownerName: sam,
                              fields: SharedListFields(title: Stamped("Shared Tasks", at: at(0)), colorHex: Stamped("#5E81F4", at: at(0)), createdAt: at(0)))
        let member = SharedMember(id: sam, name: Stamped("Sam", at: at(1)), avatar: Stamped(nil, at: at(2)), joinedAt: at(0))
        let record = SharedTasksRecords.memberRecord(member, in: list)
        record["hasAvatar"] = Int64(1)
        record["avatar"] = CKAsset(fileURL: url)
        let decoded = try XCTUnwrap(SharedTasksRecords.member(from: record))
        XCTAssertNil(decoded.avatar.value)
        XCTAssertEqual(decoded.name.value, "Sam", "the rest of the record still reads")
    }

    // MARK: - 7. A list deleted on one device doesn't come back from another

    func testAZoneGoneMakesItAgainOnlyForAListThatNeverReachedICloud() {
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .owned, listNeverSaved: true), .recreateZone,
                       "a new list whose zone isn't made yet")
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .owned, listNeverSaved: false), .applyZoneDeletion,
                       "deleted on another device")
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .owned, listNeverSaved: nil), .applyZoneDeletion,
                       "already gone here")
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .joined, listNeverSaved: true), .applyZoneDeletion)
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .owned, listNeverSaved: true, zoneRefused: .storageFull),
                       .park(.storageFull), "a zone iCloud refused isn't asked for again in a loop")
    }

    func testTheDeletionIsAppliedWithTheEditThatWasOnItsWay() throws {
        // The Mac edits a list the iPhone deleted while the Mac was offline: the deletion wins.
        let store = makeStore(me: me)
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Edited on the Mac")
        store.applySaved(recordName: SharedTasksSchema.listRecordName, listID: list.id, systemFields: Data([1]))
        XCTAssertEqual(SharedTasksSync.step(for: .zoneNotFound, scope: .owned,
                                            listNeverSaved: store.list(list.id).map { $0.systemFields == nil }), .applyZoneDeletion)
        store.applyDeletedZone(list.id)
        XCTAssertNil(store.list(list.id))
        XCTAssertFalse(store.unsent.contains { $0.listID == list.id }, "nothing of it is sent again")
        changes = []
        store.resendUnsent()
        XCTAssertTrue(changes.isEmpty)
        XCTAssertNil(SharedRows(store: { store }).row(task.id))
    }
}

// MARK: - Reviewer of brief 199 (uncommitted): the size cap on a real picture, and the ledger's bound

extension SharedStrangersTests {
    /// The existing size test uses a file of zeros, which is refused as "no picture" before its size matters: this one
    /// is a real PNG, inside the side limit and over the byte limit, so only the size check can refuse it.
    func testReviewARealPictureOverTheByteLimitIsRefused() throws {
        let side = 1_200
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in bytes.indices {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            bytes[i] = UInt8(truncatingIfNeeded: seed)
        }
        let png: Data = try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let image = try XCTUnwrap(context.makeImage())
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return data as Data
        }
        XCTAssertGreaterThan(png.count, SharedTasksRecords.maxAvatarBytes, "noise doesn't compress")
        XCTAssertLessThanOrEqual(side, SharedTasksRecords.maxAvatarSide, "within the side limit: only the size can refuse it")
        let folder = FileManager.default.temporaryDirectory.appending(path: "SharedStrangersReview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "noise.png")
        try png.write(to: url)
        XCTAssertNil(SharedTasksRecords.avatarData(at: url), "read side")
        XCTAssertNil(SharedTasksRecords.acceptableAvatar(png), "write side")
    }

    /// The ledger holds one entry per record however often it is edited and refused, and a list's entries go with it.
    func testReviewTheUnsentListHoldsOneEntryPerRecord() throws {
        let store = SharedTasksStore(persistence: .memory, clock: { [unowned self] in now })
        store.setMe(me)
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Bread")
        let name = SharedTasksSchema.taskRecordName(for: task.id)
        for i in 0..<200 {
            try store.setTitle("Bread \(i)", task: task.id, in: list.id)
            _ = store.valueToSend(for: store.ref(list, name))
            store.noteSendFailed(listID: list.id, recordName: name, kind: .save, problem: .storageFull)
        }
        XCTAssertEqual(store.unsent.filter { $0.recordName == name }.count, 1)
        XCTAssertEqual(store.unsent.count, 3, "the list record, my member record and the task")
        try store.deleteList(list.id)
        XCTAssertTrue(store.unsent.isEmpty)
    }
}
