import XCTest
import SwiftData
import HITListCore
@testable import HITList

@MainActor
final class LocalBackupTests: XCTestCase {
    private let fm = FileManager.default
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)  // 2026-05-09
    private let utc = TimeZone(identifier: "UTC")!
    private var suiteName: String!
    private var defaults: UserDefaults!
    /// Where the daily backup writes before it moves its file in (round 1): the test's own, never the app's tmp.
    private var stagingRoot: URL!

    override func setUp() async throws {
        suiteName = "HITListTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        stagingRoot = FileManager.default.temporaryDirectory.appending(path: "HITListTests-staging-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: stagingRoot)
    }

    private func tempDir() throws -> URL {
        let dir = fm.temporaryDirectory.appending(path: "HITListTests-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func day(_ n: Int) -> Date { t0.addingTimeInterval(Double(n) * 86_400) }

    func testFileNamesSortByDate() {
        let dates = [day(0), day(1), day(25), day(300), day(400)]  // crosses months and a year
        let names = dates.map { LocalBackup.fileName(for: $0, timeZone: utc) }
        XCTAssertEqual(names.first, "HITList-2026-05-09.json")
        XCTAssertEqual(names.sorted(), names)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testRotationKeepsTheNewest14AndIgnoresOtherFiles() throws {
        let dir = try tempDir()
        try Data("mine".utf8).write(to: dir.appending(path: "notes.json"))
        try Data("export".utf8).write(to: dir.appending(path: "HITList-export.json"))
        var written: [String] = []
        for i in 0..<20 { written.append(try LocalBackup.write(Data("\(i)".utf8), in: dir, now: day(i)).lastPathComponent) }

        let kept = LocalBackup.backups(in: dir).map(\.lastPathComponent)
        XCTAssertEqual(kept, Array(written.suffix(14)))
        XCTAssertTrue(fm.fileExists(atPath: dir.appending(path: "notes.json").path))
        XCTAssertTrue(fm.fileExists(atPath: dir.appending(path: "HITList-export.json").path))
    }

    func testSecondBackupOnTheSameDayReplacesTheFirst() throws {
        let dir = try tempDir()
        try LocalBackup.write(Data("morning".utf8), in: dir, now: t0)
        let url = try LocalBackup.write(Data("evening".utf8), in: dir, now: t0.addingTimeInterval(60))
        XCTAssertEqual(LocalBackup.backups(in: dir), [url])
        XCTAssertEqual(String(decoding: try Data(contentsOf: url), as: UTF8.self), "evening")
    }

    // MARK: Brief 198, the supervisor's addition (roundtrip review finding 10, experiment E8b)

    /// The device's clock set to an earlier day, with fourteen backups dated after it: the file just written has the
    /// oldest name, and rotation used to delete it and return it as written, success recorded, so the move to the new
    /// sync made no kept copy and moved a store with no backup. It is never rotated out; since round 1 the earliest of
    /// those dated more than a day after it goes instead (they were written before it, while the clock was right).
    func testABackupWrittenUnderAClockSetInThePastIsNeverRotatedOut() throws {
        let dir = try tempDir()
        let later = (1...14).map { LocalBackup.fileName(for: day($0)) }
        for name in later { try Data("later".utf8).write(to: dir.appending(path: name)) }

        let url = try LocalBackup.write(Data("today".utf8), in: dir, now: t0)
        XCTAssertTrue(fm.fileExists(atPath: url.path), "write returns a file that is there")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "today")
        // Round 1: tomorrow's name is within a day of now and stays; the earliest of those dated after it goes first.
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent),
                       [LocalBackup.fileName(for: t0)] + later.filter { $0 != LocalBackup.fileName(for: day(2)) })

        // The backup before a move: it is there, so the copy kept before the new sync can be made from it.
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()
        let other = try tempDir()
        for name in later { try Data("later".utf8).write(to: other.appending(path: name)) }
        let backup = try XCTUnwrap(try LocalBackup.run(context: container.mainContext, defaults: defaults, directory: other, now: t0,
                                                       ownsBackups: true))
        XCTAssertTrue(fm.fileExists(atPath: backup.path))
        XCTAssertNotNil(LocalBackup.keepBeforeTheNewSync(backup))
    }

    /// The same through the daily backup, which moves its file in from its own folder: it is there, and only then is
    /// the day marked done.
    func testTheDailyBackupUnderAClockSetInThePastIsKept() async throws {
        let dir = try tempDir()
        for n in 1...14 { try Data("later".utf8).write(to: dir.appending(path: LocalBackup.fileName(for: day(n)))) }
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()

        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        let today = dir.appending(path: LocalBackup.fileName(for: t0))
        XCTAssertTrue(fm.fileExists(atPath: today.path))
        XCTAssertEqual(try Snapshot.from(json: try Data(contentsOf: today)).tasks.map(\.title), ["Buy milk"])
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 14)
        XCTAssertFalse(fm.fileExists(atPath: dir.appending(path: LocalBackup.fileName(for: day(2))).path),
                       "the earliest of those dated more than a day ahead went first")
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)
    }

    // MARK: Brief 198, round 1 (review finding 2): backups dated in the future go first

    /// A clock that ran ahead for a fortnight and was then put right leaves fourteen files dated in the future, and each
    /// day's real backup, the oldest name, was the one removed: a person asking for last Tuesday had nothing. A name
    /// dated more than a day after now goes first; the file just written never does.
    func testBackupsDatedInTheFutureRotateOutFirst() throws {
        let dir = try tempDir()
        let future = (30..<44).map { LocalBackup.fileName(for: day($0)) }
        for name in future { try Data("ahead".utf8).write(to: dir.appending(path: name)) }

        for n in 0..<3 { try LocalBackup.write(Data("day \(n)".utf8), in: dir, now: day(n)) }
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent),
                       (0..<3).map { LocalBackup.fileName(for: day($0)) } + future.suffix(11),
                       "the three real days are kept, and the earliest of the future files went")

        for n in 3..<14 { try LocalBackup.write(Data("day \(n)".utf8), in: dir, now: day(n)) }
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent), (0..<14).map { LocalBackup.fileName(for: day($0)) },
                       "after a fortnight the folder holds fourteen real days")
    }

    // MARK: Brief 198, round 1 (review finding 7): the day's backup says so in the sync log

    /// A friend's sync log shows the day's backup, once, with its count and no path.
    func testTheDailyBackupSaysItWasWrittenInTheSyncLog() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        container.mainContext.insert(TaskItem(title: "Call the vet"))
        try container.mainContext.save()
        var lines: [(String, SyncLogEntry.Level, [String: String])] = []

        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { lines.append(($0, $1, $2)) }, staging: stagingRoot)?.value
        XCTAssertEqual(lines.map(\.0), ["Daily backup written (2 tasks)"])
        XCTAssertEqual(lines.first?.1, .notice)
        XCTAssertEqual(lines.first?.2, [:], "no path")
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0.addingTimeInterval(60),
                                   ownsBackups: true, syncLog: { lines.append(($0, $1, $2)) }, staging: stagingRoot)?.value
        XCTAssertEqual(lines.count, 1, "once a day")
    }

    func testDueOnlyAfter24Hours() {
        XCTAssertTrue(LocalBackup.isDue(lastBackup: nil, now: t0))
        XCTAssertFalse(LocalBackup.isDue(lastBackup: t0, now: t0.addingTimeInterval(23 * 3600 + 59 * 60)))
        XCTAssertTrue(LocalBackup.isDue(lastBackup: t0, now: t0.addingTimeInterval(24 * 3600)))
        XCTAssertTrue(LocalBackup.isDue(lastBackup: t0, now: t0.addingTimeInterval(-3600)), "clock went backwards")
    }

    /// Round 38: a process that hosts tests owns none of the device's state, so the defaults stand down here: on a
    /// Mac the test host is the real app's bundle and container, and a test that forgot to say so wrote into the
    /// real app's backups folder. Every test that means to write a backup says `ownsBackups: true` and brings a folder.
    func testTheDefaultsStandDownInATestHost() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Kept out of the real folder"))
        try container.mainContext.save()
        let task = LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0)
        XCTAssertNil(task, "the daily backup's default is the device's owner, which a test host never is")
        XCTAssertThrowsError(try LocalBackup.run(context: container.mainContext, defaults: defaults, directory: dir, now: t0))
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey))
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState)
    }

    func testRunIfDueWritesASnapshotAndSkipsUnder24Hours() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        context.insert(TaskItem(title: "Buy milk"))
        try context.save()

        await LocalBackup.runIfDue(context: context, defaults: defaults, directory: dir, now: t0, ownsBackups: true, syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        let first = try XCTUnwrap(LocalBackup.backups(in: dir).first)
        let snapshot = try Snapshot.from(json: try Data(contentsOf: first))
        XCTAssertEqual(snapshot.tasks.map(\.title), ["Buy milk"])
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)

        await LocalBackup.runIfDue(context: context, defaults: defaults, directory: dir, now: day(1).addingTimeInterval(-60), ownsBackups: true, syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 1, "under 24 h: skipped")
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)

        await LocalBackup.runIfDue(context: context, defaults: defaults, directory: dir, now: day(1), ownsBackups: true, syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 2)
    }

    /// A Debug build on the Mac opens its own HITList-Development.store but shares this folder and the
    /// last-backup date with the TestFlight app (one bundle ID): it must neither write its data as the
    /// day's backup nor mark the day as backed up, or the real data goes unsaved for 24 hours.
    func testASideStoreLeavesTheBackupsAlone() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        context.insert(TaskItem(title: "Development data"))
        try context.save()

        await LocalBackup.runIfDue(context: context, defaults: defaults, directory: dir, now: t0, ownsBackups: false)?.value
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "the TestFlight app still backs up today")

        XCTAssertThrowsError(try LocalBackup.run(context: context, defaults: defaults, directory: dir, now: t0, ownsBackups: false),
                             "Back up now says why it didn't")
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
    }

    func testEmptyStoreIsNotBackedUp() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true, syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "retried on the next activation")
    }

    // MARK: Round 32 (review 152 finding 5; 151 C14; 155 finding 8)

    /// The day's backup is built, encoded and written off the main thread, on a context of its own.
    func testTheDailyBackupRunsOffTheMainThread() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()
        var onMain: Bool?
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { _, _, _ in },
                                   staging: stagingRoot, write: { data, folder, now in
                                       onMain = Thread.isMainThread
                                       return try LocalBackup.write(data, in: folder, now: now)
                                   })?.value
        XCTAssertEqual(onMain, false)
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 1)
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)
    }

    /// A failed backup reaches the sync log as an error and Settings until one succeeds.
    func testAFailedBackupIsSaidUntilOneSucceeds() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()
        struct DiskFull: LocalizedError { var errorDescription: String? { "The disk is full." } }
        var lines: [(String, SyncLogEntry.Level)] = []
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { line, level, _ in lines.append((line, level)) },
                                   staging: stagingRoot, write: { _, _, _ in throw DiskFull() })?.value
        XCTAssertEqual(lines.map(\.0), ["The daily backup failed: The disk is full."])
        XCTAssertEqual(lines.first?.1, .error)
        XCTAssertEqual(defaults.string(forKey: LocalBackup.lastFailureKey), "The disk is full.")
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "tried again on the next activation")

        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { line, level, _ in lines.append((line, level)) }, staging: stagingRoot)?.value
        XCTAssertNil(defaults.string(forKey: LocalBackup.lastFailureKey), "a backup that succeeds clears it")
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 1)
    }

    // MARK: Brief 198 (review 2): the daily backup and an account change

    /// A daily backup's write held open until the test lets it go, so an account change can come in the middle.
    private final class HeldWrite: @unchecked Sendable {
        private let lock = NSLock()
        private let gate = DispatchSemaphore(value: 0)
        private var wasCalled = false
        private var askedFolder: URL?
        /// Whether the backup has called this writer.
        var began: Bool { lock.withLock { wasCalled } }
        /// Where the backup was asked to write, read once it has been let go.
        var folder: URL? { lock.withLock { askedFolder } }

        func write(_ data: Data, _ folder: URL, _ now: Date) throws -> URL {
            lock.withLock { wasCalled = true; askedFolder = folder }
            _ = gate.wait(timeout: .now() + 60)
            return try LocalBackup.write(data, in: folder, now: now)
        }

        func letGo() { gate.signal() }

        private final class Ended: @unchecked Sendable {
            private let lock = NSLock()
            private var ended = false
            var value: Bool { lock.withLock { ended } }
            func set() { lock.withLock { ended = true } }
        }

        /// Brief 198, round 1 (review finding 8): holds `task` for `test`. Its tear-down lets the write go and waits for
        /// the backup to end, so a test that fails half way never leaves a daily backup in flight for the next one (a
        /// later `runIfDue` would be answered nil). Waits until the backup calls this writer, and returns false at once
        /// when it ended without calling it (a writer that stopped taking the injected closure) or there was none.
        @MainActor
        func hold(_ task: Task<Void, Never>?, in test: XCTestCase) async -> Bool {
            guard let task else { return false }
            test.addTeardownBlock { [self] in
                letGo()
                await task.value
                let inFlight = await MainActor.run { LocalBackup.isDailyInFlight }
                XCTAssertFalse(inFlight, "the held backup ended in this test's tear-down")
            }
            let ended = Ended()
            Task.detached { await task.value; ended.set() }
            let deadline = Date().addingTimeInterval(60)
            while !began, !ended.value, Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
            return began
        }
    }

    /// The words a race test fails with when it has nothing to hold.
    private static let notHeld = "the daily backup did not call the writer this test holds open, or made no backup: the test no longer drives the race"

    private let alice = AccountIdentity.key(recordName: "_alice")
    private let bob = AccountIdentity.key(recordName: "_bob")

    /// Bob used this device before: `names` of his backups wait in his own set-aside folder, each holding "bob".
    private func bobsSetAsideBackups(_ dates: [Date], in root: URL) throws -> [String] {
        let folder = LocalBackup.setAsideFolder(for: bob, in: root)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = dates.map { LocalBackup.fileName(for: $0) }
        for name in names { try Data("bob".utf8).write(to: folder.appending(path: name)) }
        return names.sorted()
    }

    /// Alice's daily backup starts writing; while it writes, the account changes to Bob, whose backups come back into
    /// the visible folder. Alice's file must not arrive there after them, nor push one of Bob's out of the newest 14,
    /// nor mark Bob's day as backed up; the log says what happened.
    func testADailyBackupInFlightAtAnAccountChangeNeverLandsInTheNewAccountsFolder() async throws {
        let dir = try tempDir(), root = try tempDir()
        let bobs = try bobsSetAsideBackups((1...14).map { day(-$0) }, in: root)
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Alice's task"))
        try container.mainContext.save()
        let held = HeldWrite()
        var lines: [(String, SyncLogEntry.Level, [String: String])] = []

        let task = LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                        syncLog: { lines.append(($0, $1, $2)) }, staging: stagingRoot, write: held.write)
        guard await held.hold(task, in: self) else { return XCTFail(Self.notHeld) }
        let change = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: dir, root: root, defaults: defaults)
        XCTAssertEqual(change.restored, 14)
        held.letGo()
        await task?.value

        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent), bobs,
                       "Bob's fourteen, none rotated away, and no file of Alice's tasks among them")
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "Bob's own first backup is due at the next activation")
        XCTAssertNil(defaults.string(forKey: LocalBackup.lastFailureKey), "nothing failed")
        let folder = try XCTUnwrap(held.folder)
        XCTAssertNotEqual(folder.standardizedFileURL, dir.standardizedFileURL, "written aside first, never straight into the backups folder")
        XCTAssertFalse(fm.fileExists(atPath: folder.path), "the copy begun under Alice is kept nowhere")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.1, .error)
        XCTAssertEqual(lines.first?.0, LocalBackup.discardedAfterAccountChange)
        XCTAssertEqual(lines.first?.2, ["file": LocalBackup.fileName(for: t0)])
    }

    /// The same, where Bob already had a backup of the same day: it comes back and stays his, never replaced by Alice's.
    func testADailyBackupInFlightAtAnAccountChangeNeverReplacesTheNewAccountsBackupOfTheSameDay() async throws {
        let dir = try tempDir(), root = try tempDir()
        let bobs = try bobsSetAsideBackups([day(-1), t0], in: root)
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Alice's task"))
        try container.mainContext.save()
        let held = HeldWrite()

        let task = LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                        syncLog: { _, _, _ in }, staging: stagingRoot, write: held.write)
        guard await held.hold(task, in: self) else { return XCTFail(Self.notHeld) }
        LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: dir, root: root, defaults: defaults)
        held.letGo()
        await task?.value

        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent), bobs)
        for name in bobs {
            XCTAssertEqual(try String(contentsOf: dir.appending(path: name), encoding: .utf8), "bob", "\(name) is still Bob's")
        }
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey))
    }

    /// Round 1 (review finding 4b): a kill between the write and the move leaves the daily backup's own folder, a whole
    /// copy of the tasks, in tmp. Round 2: it is swept only as a day's backup starts, never at an activation at which
    /// nothing is due; one older than an hour goes, a fresh one and anything not its own stay, and nothing goes while a
    /// backup is in flight.
    func testAFolderLeftByAnInterruptedDailyBackupIsRemovedWhenTheNextBackupStarts() async throws {
        let dir = try tempDir()
        let old = stagingRoot.appending(path: LocalBackup.stagingPrefix + "left by a kill", directoryHint: .isDirectory)
        let fresh = stagingRoot.appending(path: LocalBackup.stagingPrefix + "a minute old", directoryHint: .isDirectory)
        let other = stagingRoot.appending(path: "Something else", directoryHint: .isDirectory)
        let hoursAgo = Date().addingTimeInterval(-2 * 3600)
        func leave(_ folder: URL, made: Date? = nil) throws {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appending(path: LocalBackup.fileName(for: t0)))
            if let made { try fm.setAttributes([.creationDate: made, .modificationDate: made], ofItemAtPath: folder.path) }
        }
        try leave(fresh)
        try leave(other, made: hoursAgo)
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()
        let held = HeldWrite()

        let task = LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                        syncLog: { _, _, _ in }, staging: stagingRoot, write: held.write)
        guard await held.hold(task, in: self) else { return XCTFail(Self.notHeld) }
        // Left while this backup is in flight (the sweep as it began would already have removed it).
        try leave(old, made: hoursAgo)
        XCTAssertNil(LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                          syncLog: { _, _, _ in }, staging: stagingRoot), "one daily backup at a time")
        XCTAssertTrue(fm.fileExists(atPath: old.path), "nothing is removed while a backup is in flight")
        held.letGo()
        await task?.value
        XCTAssertTrue(fm.fileExists(atPath: dir.appending(path: LocalBackup.fileName(for: t0)).path))

        // The next activation: the day is done, so nothing is written and tmp is not even listed.
        XCTAssertNil(LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0.addingTimeInterval(60),
                                          ownsBackups: true, syncLog: { _, _, _ in }, staging: stagingRoot))
        XCTAssertTrue(fm.fileExists(atPath: old.path), "nothing due: left until the next day's backup")

        // The next day's backup: the folder left by a kill goes as it starts.
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: day(1), ownsBackups: true,
                                   syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertTrue(fm.fileExists(atPath: dir.appending(path: LocalBackup.fileName(for: day(1))).path))
        XCTAssertFalse(fm.fileExists(atPath: old.path), "an hour old: removed")
        XCTAssertTrue(fm.fileExists(atPath: fresh.path), "a minute old: perhaps another backup's, left")
        XCTAssertTrue(fm.fileExists(atPath: other.path), "not the daily backup's: left")
    }

    /// Round 2: the sweep's line names a test's own folder as such; the app's own tmp keeps the plain words.
    func testTheSweepsLineNamesATestsFolderAsSuch() {
        XCTAssertEqual(LocalBackup.leftStagingLine(removed: 1, root: stagingRoot),
                       "Local backup (a test's folder): 1 folder(s) left in tmp by an interrupted daily backup removed")
        XCTAssertEqual(LocalBackup.leftStagingLine(removed: 2, root: FileManager.default.temporaryDirectory),
                       "Local backup: 2 folder(s) left in tmp by an interrupted daily backup removed")
    }

    /// Round 1 (review finding 8): the race tests stand alone. One whose backup no longer calls the writer it holds (a
    /// writer that stopped taking the injected closure) fails at once with words, not after a minute's wait, and one with
    /// no backup to hold fails at once too; the tear-down leaves no daily backup in flight for the next test.
    func testARaceTestSaysAtOnceWhenTheBackupDoesNotCallItsWriter() async throws {
        let dir = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()
        let held = HeldWrite()
        let started = Date()

        let task = LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                        syncLog: { _, _, _ in }, staging: stagingRoot,
                                        write: { try LocalBackup.write($0, in: $1, now: $2) })
        let heldIt = await held.hold(task, in: self)
        XCTAssertFalse(heldIt, "the backup never called the held writer")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "said at once, not after the minute's wait")
        let heldNothing = await held.hold(nil, in: self)
        XCTAssertFalse(heldNothing, "no backup to hold")
        XCTAssertFalse(LocalBackup.isDailyInFlight)
    }

    /// What 0.9.21's daily backup did in the backups folder it still does now that it is written aside and moved in: it
    /// replaces the day's earlier file and keeps the newest 14, leaving other files alone.
    func testTheDailyBackupStillReplacesTheDaysEarlierFileAndKeepsTheNewest14() async throws {
        let dir = try tempDir()
        for n in 1...14 { try Data("older".utf8).write(to: dir.appending(path: LocalBackup.fileName(for: day(-n)))) }
        try Data("this morning".utf8).write(to: dir.appending(path: LocalBackup.fileName(for: t0)))
        try Data("mine".utf8).write(to: dir.appending(path: "notes.json"))
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()

        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent),
                       ((1...13).reversed().map { day(-$0) } + [t0]).map { LocalBackup.fileName(for: $0) })
        let today = try Snapshot.from(json: try Data(contentsOf: dir.appending(path: LocalBackup.fileName(for: t0))))
        XCTAssertEqual(today.tasks.map(\.title), ["Buy milk"], "the day's earlier file is replaced")
        XCTAssertTrue(fm.fileExists(atPath: dir.appending(path: "notes.json").path))
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)
    }

    /// What 0.9.21 did when the backup finished first is unchanged: the day's file is written and marked done, and the
    /// account change then sets it aside with Alice's backups and forgets the date.
    func testADailyBackupThatFinishesBeforeAnAccountChangeLeavesWithItsAccount() async throws {
        let dir = try tempDir(), root = try tempDir()
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Alice's task"))
        try container.mainContext.save()

        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: true,
                                   syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        let today = LocalBackup.fileName(for: t0)
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent), [today])
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)

        let change = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: dir, root: root, defaults: defaults)
        XCTAssertEqual(change, LocalBackup.SetAside(movedAside: 1, restored: 0))
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
        let hers = try XCTUnwrap(LocalBackup.backups(in: LocalBackup.setAsideFolder(for: alice, in: root)).first)
        XCTAssertEqual(try Snapshot.from(json: try Data(contentsOf: hers)).tasks.map(\.title), ["Alice's task"])
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey))
    }

    /// The log names the file from /Library/ on, never the home folder (which holds the Mac user's short name).
    func testTheLogPathLeavesOutTheHomeFolder() {
        let mac = URL(filePath: "/Users/someone/Library/Containers/com.trammells.hitlist/Data/Documents/HITList-2026-11-16.json")
        XCTAssertEqual(LocalBackup.shownPath(mac), "/Library/Containers/com.trammells.hitlist/Data/Documents/HITList-2026-11-16.json")
        let phone = URL(filePath: "/var/mobile/Containers/Data/Application/ABC/Documents/HITList-2026-11-16.json")
        XCTAssertEqual(LocalBackup.shownPath(phone), "Documents/HITList-2026-11-16.json")
    }

    /// Backups leave out the profile; the footer says so (151 C12).
    func testTheFooterSaysTheProfileIsNotInBackups() {
        XCTAssertTrue(BackupsGroup.footer.hasSuffix(BackupsGroup.profileLine))
        XCTAssertEqual(BackupsGroup.profileLine, "Your name and picture are not in backups.")
    }
}
