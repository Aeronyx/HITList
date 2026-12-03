import XCTest
import SwiftData
import Security
import HITListCore
@testable import HITList

/// The Stream ring's inbox on a device (brief 176), against a relay in this process (`StreamInboxFakeRelay`, reached
/// through `URLProtocol`): captures become tasks by Siri's road, the ack carries exactly what was handled, nothing is
/// added twice, the "starts with Task" rule, a failed save and a relay that is down leave everything for next time.
@MainActor
final class StreamInboxTests: XCTestCase {
    private var container: ModelContainer!
    private var suite: String!
    private var defaults: UserDefaults!
    private var relay: StreamInboxFakeRelay!
    private var logged: [String] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        suite = "StreamInboxTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        relay = StreamInboxFakeRelay()
        logged = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
        relay = nil
    }

    private struct SaveFailed: Error {}

    /// A save that fails as `TaskActions.create`'s does: the task is inserted, then the save throws.
    private static func failingSave(_ text: String, in context: ModelContext) throws -> UUID {
        context.insert(TaskItem(title: text))
        throw SaveFailed()
    }

    private func inbox(failing: Set<String> = [], storeIsReal: Bool = true, active: Bool = true,
                       pushEnvironment: InboxPushRegistration.Environment = .development) -> StreamInbox {
        StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                    storeIsReal: { storeIsReal }, isActive: { active }, pushEnvironment: { pushEnvironment },
                    addTask: { text, now, context in
                        if failing.contains(text) { return try Self.failingSave(text, in: context) }
                        return try StreamInbox.addThroughQuickAdd(text, now, context)
                    },
                    log: { [weak self] line, _ in self?.logged.append(line) })
    }

    private func connected(failing: Set<String> = [], storeIsReal: Bool = true, active: Bool = true,
                           pushEnvironment: InboxPushRegistration.Environment = .development) async throws -> StreamInbox {
        let inbox = inbox(failing: failing, storeIsReal: storeIsReal, active: active, pushEnvironment: pushEnvironment)
        let problem = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(problem)
        XCTAssertTrue(inbox.isConnected)
        return inbox
    }

    /// Waits for `condition`, up to `seconds`; whether it came.
    private func eventually(_ seconds: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private var claims: Int { relay.requests.filter { $0.path == InboxAPI.Endpoint.claim.rawValue }.count }

    private func tasks() throws -> [TaskItem] {
        try container.mainContext.fetch(FetchDescriptor<TaskItem>()).sorted { $0.title < $1.title }
    }

    private func task(_ title: String) throws -> TaskItem {
        try XCTUnwrap(try tasks().first { $0.title == title }, "“\(title)” was made")
    }

    // MARK: Captures become tasks

    func testCapturesBecomeTasksWithTheirDatesPriorityAndGroup() async throws {
        relay.add("int-1", "Call the dentist tomorrow at 9am p2.")
        relay.add("int-2", "Task: buy milk #Errands")
        relay.add("int-3", "To do, water the plants friday")
        let inbox = try await connected()
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 3)
        XCTAssertNil(result.problem)

        let calendar = Calendar.current
        let dentist = try task("Call the dentist")
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        XCTAssertEqual(dentist.dueDate, calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))
        XCTAssertTrue(dentist.hasDueTime)
        XCTAssertEqual(dentist.priorityValue, .p2)
        XCTAssertNil(dentist.project, "no #Group: the Inbox")

        let milk = try task("Buy milk")
        XCTAssertEqual(milk.project?.name, "Errands", "a #Group that didn't exist is made, as quick add makes it")
        XCTAssertNil(milk.dueDate)

        let plants = try task("Water the plants")
        let due = try XCTUnwrap(plants.dueDate)
        XCTAssertEqual(calendar.component(.weekday, from: due), 6, "Friday")
        XCTAssertFalse(plants.hasDueTime)

        XCTAssertEqual(relay.acks, [["int-1", "int-2", "int-3"]])
        XCTAssertEqual(relay.waitingIDs, [], "handed over")
        XCTAssertEqual(inbox.addedToday, 3)
        XCTAssertNotNil(inbox.lastCaptureAt)
        XCTAssertTrue(logged.contains { $0.contains("3 added") })
        for line in logged {
            XCTAssertFalse(line.contains("dentist") || line.contains("milk") || line.contains("plants"),
                           "the log carries counts, never a capture's words: \(line)")
        }
    }

    /// A spoken title begins with a capital once quick add has taken its words out (brief 195; brief 189's review found
    /// it): "Task, tomorrow call mom" is "Call mom", not "call mom". A first word with capitals of its own stays as said,
    /// and the note written before the save names the title the task gets.
    func testASpokenTitleBeginsWithACapital() async throws {
        relay.add("int-1", "Task, tomorrow call mom.")
        relay.add("int-2", "Task, at 4pm pick up the kids.")
        relay.add("int-3", "Task: tomorrow iPhone case")
        relay.add("int-4", "Task, p2 email the landlord")
        let inbox = try await connected()
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 4)
        let calendar = Calendar.current
        let mom = try task("Call mom")
        XCTAssertEqual(mom.dueDate, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())))
        XCTAssertTrue(try tasks().contains { $0.title == "Pick up the kids" && $0.hasDueTime })
        XCTAssertNotNil(try? task("iPhone case"))
        XCTAssertEqual(try task("Email the landlord").priorityValue, .p2)
        // The capital is read with this store's Groups, as the task is (review round 1): a two-word Group keeps its words.
        container.mainContext.insert(Project(name: "Home Improvement"))
        relay.add("int-5", "Task, #home improvement fix sink tomorrow.")
        _ = await inbox.check(.checkNow)
        let sink = try task("Fix sink")
        XCTAssertEqual(sink.project?.name, "Home Improvement")
        XCTAssertFalse(try tasks().contains { $0.title.first?.isLowercase == true && $0.title != "iPhone case" })
        // The note's title is the task's: a kill between the save and the ack finds the task by it.
        let said = QuickAddParser().capitalizingTitle(in: "Tomorrow call mom")
        XCTAssertEqual(StreamInbox.expectedTitle(said, now: Date(), in: container.mainContext), "Call mom")
    }

    /// A capture that is all date, time or priority is never dropped (brief 195, review round 1, finding 7): with nothing
    /// left for a title, the words as said are the title, and what was read from them still applies. Before, the capture
    /// was counted skipped and acknowledged, so it left Stream with nothing saved.
    func testACaptureThatIsAllDateKeepsItsWordsAsItsTitle() async throws {
        relay.add("int-1", "Task, tomorrow at 4pm.")
        relay.add("int-2", "Task, p2.")
        let inbox = try await connected()
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(result.skipped, 0)
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let dated = try task("Tomorrow at 4pm")
        XCTAssertEqual(dated.dueDate, calendar.date(bySettingHour: 16, minute: 0, second: 0, of: tomorrow))
        XCTAssertTrue(dated.hasDueTime)
        XCTAssertEqual(try task("P2").priorityValue, .p2)
        XCTAssertEqual(relay.acks, [["int-1", "int-2"]])
        // The note written before the save names the title the task gets.
        XCTAssertEqual(StreamInbox.expectedTitle("Tomorrow at 4pm", now: Date(), in: container.mainContext), "Tomorrow at 4pm")
    }

    func testTheAckCarriesExactlyTheHandledIDs() async throws {
        relay.add("a", "Task: call mom")
        relay.add("b", "Remember where I parked")
        relay.add("c", "Task: fail this one")
        relay.add("test-1", InboxAPI.testText)
        let inbox = try await connected(failing: ["Fail this one"])
        _ = await inbox.setOnlyStartingWithTask(true)
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 2, "a, and the relay's test capture whatever the rule says")
        XCTAssertEqual(result.skipped, 1, "b is left in Stream by the rule")
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(relay.acks, [["a", "b", "test-1"]], "added or left by the rule; the failed save is not acked")
        XCTAssertEqual(relay.waitingIDs, ["c"])
        XCTAssertEqual(result.problem, .notSaved(1))
        XCTAssertEqual(try tasks().map(\.title), ["Call mom", InboxAPI.testText])
        XCTAssertEqual(inbox.problem?.words, "A capture couldn't be added. It stays in your relay for next time.")
    }

    func testTheStartsWithTaskRule() async throws {
        relay.add("a", "Task. Book the car service")
        relay.add("b", "Remember where I parked")
        relay.add("c", "Tasks are piling up")
        let inbox = try await connected()
        _ = await inbox.setOnlyStartingWithTask(true)
        XCTAssertTrue(defaults.bool(forKey: StreamInboxSettings.onlyStartingWithTaskKey), "kept")
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(try tasks().map(\.title), ["Book the car service"])
        XCTAssertEqual(result.skipped, 2)
        XCTAssertEqual(relay.acks, [["a", "b", "c"]], "the others are handed over too: they stay only in Stream")

        _ = await inbox.setOnlyStartingWithTask(false)
        relay.add("d", "Remember where I parked.")
        await inbox.check(.checkNow)
        XCTAssertEqual(try tasks().map(\.title), ["Book the car service", "Remember where I parked"], "rule off: every capture")
    }

    // MARK: Never twice, never lost

    func testAnIDAddedBeforeIsNeverAddedTwice() async throws {
        relay.add("a", "Buy milk")
        let inbox = try await connected()
        relay.acksFail = true
        var result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.problem, .relayTrouble(500))
        XCTAssertEqual(relay.waitingIDs, ["a"], "not handed over: the ack didn't arrive")
        // The ack's own memory lost too (a kill at the worst moment): the relay offers "a" again to this device.
        defaults.removeObject(forKey: StreamInboxSettings.unackedKey)
        relay.acksFail = false
        result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.skipped, 1, "added here before")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"], "one task, not two")
        XCTAssertEqual(relay.waitingIDs, [])
    }

    func testAnAckThatFailedGoesFirstNextTime() async throws {
        relay.add("a", "Buy milk")
        let inbox = try await connected()
        relay.acksFail = true
        await inbox.check(.checkNow)
        XCTAssertEqual(defaults.stringArray(forKey: StreamInboxSettings.unackedKey), ["a"], "kept for next time")
        relay.acksFail = false
        let before = relay.requests.count
        await inbox.check(.checkNow)
        let next = relay.requests.dropFirst(before).map(\.path)
        XCTAssertEqual(next.first, InboxAPI.Endpoint.ack.rawValue, "the waiting ack goes before the claim")
        XCTAssertEqual(relay.acks.last, ["a"])
        XCTAssertEqual(relay.waitingIDs, [])
        XCTAssertEqual(try tasks().count, 1)
        XCTAssertNil(defaults.stringArray(forKey: StreamInboxSettings.unackedKey).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Review finding 5: the stub inserts, as `TaskActions.create` does, before its save throws. What that capture
    /// inserted (the task, and a Group it made) is taken out again; George's own unsaved edits are left alone; the retry
    /// adds it once.
    func testASaveThatFailsIsNotAckedAndLeavesNothingBehind() async throws {
        relay.add("a", "Water the plants #Garden")
        var failing = true
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                storeIsReal: { true },
                                addTask: { text, now, context in
                                    if failing {
                                        let group = Project(name: "Garden")
                                        context.insert(group)
                                        context.insert(TaskItem(title: "Water the plants", project: group))
                                        throw SaveFailed()
                                    }
                                    return try StreamInbox.addThroughQuickAdd(text, now, context)
                                },
                                log: { _, _ in })
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        let context = container.mainContext
        context.insert(TaskItem(title: "George's unsaved draft"))
        var result = await inbox.check(.checkNow)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(relay.acks, [], "nothing handled, nothing acked")
        XCTAssertEqual(relay.waitingIDs, ["a"])
        XCTAssertEqual(context.insertedModelsArray.count, 1, "only George's draft waits to be saved")
        try context.save()
        XCTAssertEqual(try tasks().map(\.title), ["George's unsaved draft"], "a later save writes nothing of the capture")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).filter { $0.name == "Garden" }.count, 0, "nor its Group")
        failing = false
        result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 1, "offered again to this device at once (its own claim), and saved this time")
        XCTAssertEqual(relay.acks, [["a"]])
        XCTAssertNil(inbox.problem)
        XCTAssertEqual(try tasks().map(\.title), ["George's unsaved draft", "Water the plants"], "once")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).filter { $0.name == "Garden" }.count, 1)
    }

    /// Review finding 5, the kill window: a task saved, then the app killed before the capture's id was written down.
    /// The note made before the save finds the task by its title and time, so the capture is acked, not added again.
    func testAKillBetweenTheSaveAndItsNoteAddsNothingTwice() async throws {
        relay.add("k", "Book the car service")
        let inbox = try await connected()
        let started = Date()
        _ = try StreamInbox.addThroughQuickAdd("Book the car service", started, container.mainContext)
        StreamInboxSettings(defaults: defaults).addingNow = .init(id: "k", title: "Book the car service", startedAt: started)
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(try tasks().map(\.title), ["Book the car service"], "one task, not two")
        XCTAssertEqual(relay.acks, [["k"]])
        XCTAssertNil(StreamInboxSettings(defaults: defaults).addingNow, "the note is cleared")
    }

    func testARelayThatIsDownLeavesEverythingForNextTimeAndSaysSo() async throws {
        relay.add("a", "Buy milk")
        let inbox = try await connected()
        relay.isDown = true
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.problem, .unreachable)
        XCTAssertEqual(inbox.problem?.words, "Couldn't reach your relay. Captures wait there for next time.")
        XCTAssertEqual(try tasks().count, 0)
        XCTAssertEqual(relay.acks, [])
        XCTAssertEqual(relay.waitingIDs, ["a"])
        XCTAssertTrue(logged.contains { $0.contains("Couldn't reach your relay") }, "said once in the log")
        relay.isDown = false
        await inbox.check(.checkNow)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
        XCTAssertNil(inbox.problem)
    }

    func testNothingIsTakenWhileTheStoreCouldNotBeOpened() async throws {
        relay.add("a", "Buy milk")
        let inbox = try await connected(storeIsReal: false)
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.problem, .storeUnavailable)
        XCTAssertFalse(relay.requests.contains { $0.path == InboxAPI.Endpoint.claim.rawValue },
                       "an in-memory store is thrown away at quit: nothing is claimed into it")
        XCTAssertEqual(relay.waitingIDs, ["a"])
    }

    // MARK: Connecting

    func testConnectingAsksTheRelayFirst() async throws {
        let inbox = inbox()
        let notALink = await inbox.connect(linkText: "hello", checkAfter: false)
        XCTAssertEqual(notALink, .notALink)
        XCTAssertEqual(StreamInboxProblem.notALink.words, "That isn't an inbox link")
        let wrongKey = "https://\(relay.host)/#\(String(repeating: "0", count: 64))"
        let refused = await inbox.connect(linkText: wrongKey, checkAfter: false)
        XCTAssertEqual(refused, .keyRefused)
        XCTAssertFalse(inbox.isConnected)
        relay.isDown = true
        let unreachable = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertEqual(unreachable, .unreachable)
        XCTAssertFalse(inbox.isConnected)
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.originKey), "nothing kept until the relay said yes")
        relay.isDown = false
        let connected = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(connected)
        XCTAssertTrue(inbox.isConnected)
        XCTAssertEqual(defaults.string(forKey: StreamInboxSettings.originKey), "https://\(relay.host)")
        XCTAssertEqual(inbox.relayStatus?.stream?.connected, nil, "this fake has no Stream connection")
        XCTAssertEqual(relay.requests.last?.authorization, "Bearer \(relay.key)")
        XCTAssertFalse(relay.requests.contains { $0.path.contains(relay.key) }, "the key never rides in a URL")

        inbox.disconnect()
        XCTAssertFalse(inbox.isConnected)
        XCTAssertNil(inbox.link)
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.originKey))
        let checked = await inbox.check(.checkNow)
        XCTAssertFalse(checked.ran, "nothing is asked once disconnected")
    }

    func testAConnectionComesBackAtTheNextLaunchAndEachDeviceHasItsOwnID() async throws {
        let keys = MemoryInboxKey()
        let first = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client, log: { _, _ in })
        _ = await first.connect(linkText: relay.link, checkAfter: false)
        let again = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client, log: { _, _ in })
        XCTAssertTrue(again.isConnected)
        XCTAssertEqual(again.link, first.link)
        XCTAssertEqual(again.deviceID, first.deviceID, "made once")
        #if os(macOS)
        XCTAssertTrue(first.deviceID?.hasPrefix("Mac-") == true)
        #else
        XCTAssertTrue(first.deviceID?.hasPrefix("iPhone-") == true || first.deviceID?.hasPrefix("iPad-") == true)
        #endif
        let restored = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                   log: { _, _ in })
        XCTAssertNil(restored.link, "an address whose key isn't on this device is forgotten when the key is first wanted")
        XCTAssertFalse(restored.isConnected)
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.originKey))
    }

    /// Round 37, brief 179 (finding 2) and its review (finding 1): the id lives in the Keychain beside the key,
    /// `ThisDeviceOnly`, never in the settings a backup or Migration Assistant carries. A restored device (the old one's
    /// settings, no key) connects under an id of its own, so it and the one it came from never claim as one.
    func testARestoredDeviceConnectsUnderAnIDOfItsOwn() async throws {
        let old = try await connected()
        let oldID = try XCTUnwrap(old.deviceID)
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.deviceKey), "not in the settings")
        // The new device: the old one's settings, restored, and no key.
        let restoredDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".restored"))
        defer { restoredDefaults.removePersistentDomain(forName: suite + ".restored") }
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix("streamInbox.") {
            restoredDefaults.set(value, forKey: name)
        }
        let otherContainer = ModelContainerFactory.preview()
        let restored = StreamInbox(container: otherContainer, defaults: restoredDefaults, keyStore: MemoryInboxKey(),
                                   client: relay.client, storeIsReal: { true }, log: { _, _ in })
        XCTAssertNil(restored.link, "the key never travels")
        let problem = await restored.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(problem)
        XCTAssertNotEqual(restored.deviceID, oldID, "connected fresh: an id nobody else has")
        #if os(macOS)
        XCTAssertTrue(restored.deviceID?.hasPrefix("Mac-") == true)
        #endif

        // A capture held for the old device (its ack lost) is never offered to the restored one meanwhile.
        relay.add("held", "Buy milk")
        relay.acksFail = true
        await old.check(.checkNow)
        relay.acksFail = false
        let taken = await restored.check(.checkNow)
        XCTAssertEqual(taken.added, 0, "held for the device that claimed it")
        XCTAssertEqual(try otherContainer.mainContext.fetch(FetchDescriptor<TaskItem>()).count, 0)
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertEqual(claim.json["device"] as? String, restored.deviceID)
    }

    /// Review finding 1, the 0.9.19 update: George's Mac and iPhone kept their id in the settings and their key in the
    /// Keychain. The first launch that finds the key moves the id into the Keychain (their held captures and push
    /// tokens hang on it) and takes it out of the settings.
    func testTheUpdateFrom0919MovesTheIDIntoTheKeychain() async throws {
        defaults.set("Mac-0919AAAA", forKey: StreamInboxSettings.deviceKey)
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let keys = MemoryInboxKey(relay.key)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        XCTAssertNil(inbox.deviceID, "nothing read while the app is being made")
        relay.add("a", "Buy milk")
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue }?.json["device"] as? String,
                       "Mac-0919AAAA", "the same id")
        XCTAssertEqual(inbox.deviceID, "Mac-0919AAAA")
        XCTAssertEqual(keys.readDeviceID(), .found("Mac-0919AAAA"), "kept beside the key")
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.deviceKey), "and gone from the settings")
        let next = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                               storeIsReal: { true }, log: { _, _ in })
        await next.check(.checkNow)
        XCTAssertEqual(next.deviceID, "Mac-0919AAAA", "the next launch reads it from the Keychain")
    }

    /// Review finding 1, a restore from 0.9.19: the id in the settings and no key. It is never adopted or claimed
    /// under; Connect makes the device's own.
    func testARestoreFrom0919NeverClaimsUnderTheOldID() async throws {
        defaults.set("Mac-0919AAAA", forKey: StreamInboxSettings.deviceKey)
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let keys = MemoryInboxKey()
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        let first = await inbox.check(.launch)
        XCTAssertFalse(first.ran, "no key: not connected")
        XCTAssertEqual(keys.readDeviceID(), .notFound, "nothing adopted")
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        await inbox.check(.checkNow)
        let id = try XCTUnwrap(inbox.deviceID)
        XCTAssertNotEqual(id, "Mac-0919AAAA")
        XCTAssertEqual(keys.readDeviceID(), .found(id))
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.deviceKey))
        XCTAssertFalse(relay.requests.contains { ($0.json["device"] as? String) == "Mac-0919AAAA" }, "never claimed under")
    }

    /// Review finding 1: a Keychain that can't be read, at launch or at Connect, makes no id by accident and sends no
    /// claim without one; the id in the settings waits until it can be read.
    func testAnUnreadableKeychainNeverMakesAnIDNorClaimsWithoutOne() async throws {
        final class Locked: StreamInboxKeyStore {
            var locked = true
            var key: String?
            var deviceID: String?
            var savedIDs: [String] = []
            init(key: String?) { self.key = key }
            func read() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : key.map(StreamInboxKeyRead.found) ?? .notFound }
            func save(_ key: String) throws { self.key = key }
            func remove() { key = nil }
            func readDeviceID() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : deviceID.map(StreamInboxKeyRead.found) ?? .notFound }
            func saveDeviceID(_ id: String) throws { savedIDs.append(id); deviceID = id }
        }
        // At launch: the key there, the id still in the settings, the Keychain locked.
        defaults.set("Mac-0919AAAA", forKey: StreamInboxSettings.deviceKey)
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let keys = Locked(key: relay.key)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        let locked = await inbox.check(.checkNow)
        XCTAssertEqual(locked.problem, .keyUnavailable)
        XCTAssertEqual(claims, 0, "no claim")
        XCTAssertNil(inbox.deviceID)
        XCTAssertEqual(keys.savedIDs, [])
        XCTAssertEqual(defaults.string(forKey: StreamInboxSettings.deviceKey), "Mac-0919AAAA", "not lost")
        keys.locked = false
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.deviceID, "Mac-0919AAAA")
        XCTAssertEqual(keys.savedIDs, ["Mac-0919AAAA"])

        // At Connect: the Keychain locked again on another device with nothing on it yet.
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".other"))
        defer { otherDefaults.removePersistentDomain(forName: suite + ".other") }
        let other = Locked(key: nil)
        let fresh = StreamInbox(container: ModelContainerFactory.preview(), defaults: otherDefaults, keyStore: other,
                                client: relay.client, storeIsReal: { true }, log: { _, _ in })
        let before = relay.requests.count
        let refused = await fresh.connect(linkText: relay.link, checkAfter: false)
        XCTAssertEqual(refused, .keyUnavailable)
        XCTAssertFalse(fresh.isConnected)
        XCTAssertNil(fresh.deviceID)
        XCTAssertEqual(other.savedIDs, [], "no id made by accident")
        XCTAssertEqual(relay.requests.count, before, "nothing asked")
    }

    /// Review finding 1: Disconnect, then Connect on the same device, keeps its id (the device's, not the connection's)
    /// and what it handled and couldn't ack: the ack goes first, the capture is never a second task.
    func testADisconnectAndConnectKeepsTheIDAndTheAcksThatWait() async throws {
        relay.add("a", "Buy milk")
        let inbox = try await connected()
        let firstID = inbox.deviceID
        relay.acksFail = true
        let first = await inbox.check(.checkNow)
        XCTAssertEqual(first.added, 1)
        relay.acksFail = false
        inbox.disconnect()
        let settings = StreamInboxSettings(defaults: defaults)
        XCTAssertEqual(settings.addedIDs, ["a"], "kept through the Disconnect")
        XCTAssertEqual(settings.unackedIDs, ["a"], "and so is the ack that waits")
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertEqual(inbox.deviceID, firstID, "the same id")
        XCTAssertEqual(settings.unackedIDs, ["a"])
        let before = relay.requests.count
        await inbox.check(.checkNow)
        XCTAssertEqual(relay.requests.dropFirst(before).first?.path, InboxAPI.Endpoint.ack.rawValue, "the waiting ack first")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"], "one task, not two")
        XCTAssertEqual(relay.waitingIDs, [], "and acked")
    }

    /// `StreamInbox.start` runs in `App.init`: the Keychain waits for the first check, and is read once.
    func testTheKeychainIsReadWhenTheKeyIsFirstWantedAndOnce() async throws {
        final class CountingKey: StreamInboxKeyStore {
            var reads = 0
            let key: String
            init(_ key: String) { self.key = key }
            func read() -> StreamInboxKeyRead { reads += 1; return .found(key) }
            func save(_ key: String) throws {}
            func remove() {}
            func readDeviceID() -> StreamInboxKeyRead { .found("Mac-COUNTING") }
            func saveDeviceID(_ id: String) throws {}
        }
        let keys = CountingKey(relay.key)
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        XCTAssertEqual(keys.reads, 0, "nothing read while the app is being made")
        XCTAssertTrue(inbox.isConnected)
        relay.add("a", "Buy milk")
        await inbox.check(.checkNow)
        await inbox.check(.checkNow)
        XCTAssertEqual(keys.reads, 1)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
    }

    func testATestCaptureArrivesAsATask() async throws {
        let inbox = try await connected()
        _ = await inbox.setOnlyStartingWithTask(true)
        let sent = await inbox.sendTest()
        XCTAssertNil(sent)
        XCTAssertEqual(try tasks().map(\.title), [InboxAPI.testText])
    }

    func testTwoDevicesNeverBothTakeOne() async throws {
        relay.add("a", "Buy milk")
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".other"))
        defer { otherDefaults.removePersistentDomain(forName: suite + ".other") }
        let mac = try await connected()
        let otherContainer = ModelContainerFactory.preview()
        let phone = StreamInbox(container: otherContainer, defaults: otherDefaults, keyStore: MemoryInboxKey(),
                                client: relay.client, storeIsReal: { true }, log: { _, _ in })
        _ = await phone.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNotEqual(mac.deviceID, phone.deviceID)
        relay.acksFail = true
        await mac.check(.checkNow)
        relay.acksFail = false
        let phoneResult = await phone.check(.checkNow)
        XCTAssertEqual(phoneResult.added, 0, "held for the Mac an hour")
        XCTAssertEqual(try otherContainer.mainContext.fetch(FetchDescriptor<TaskItem>()).count, 0)
    }

    // MARK: Reminders

    func testAReminderFromACaptureIsScheduledLikeAnyOther() async throws {
        relay.add("a", "Call the dentist tomorrow at 9am")
        let inbox = try await connected()
        var reasons: [String] = []
        let observers = NotificationScheduler.observeTriggers { reasons.append($0) }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }
        await inbox.check(.checkNow)
        XCTAssertTrue(reasons.contains("local change"), "the scheduler hears the save, as for a task typed on the card")
        let task = try task("Call the dentist")
        let now = Date()
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(task, now: now)], now: now)
        let request = try XCTUnwrap(plan.requests.first { $0.taskID == task.id })
        XCTAssertEqual(request.kind, .due)
        XCTAssertEqual(request.triggerDate, task.dueDate)
    }

    /// The start of the minute `date` is in.
    private func minute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }

    /// "9:05am", as George would say it.
    private func spoken(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mma"
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        return formatter.string(from: date)
    }

    private func task(startingWith words: String) throws -> TaskItem {
        try XCTUnwrap(try tasks().first { $0.title.hasPrefix(words) }, "“\(words)…” was made")
    }

    /// Round 3, finding 1: what fell due between the words and their arrival goes off on arrival, as a notification now
    /// and once: a reminder moment ("remind me in 10 minutes" said 12 minutes ago), a due time from now ("in 2 hours"
    /// said 2 h 5 min ago), a clock time ("at 9:05" said at 8:55 and taken at 9:10).
    func testALateCapturesReminderGoesOffOnArrival() async throws {
        let now = Date()
        let fiveAgo = minute(now.addingTimeInterval(-300))
        relay.add("car", "Move the car, remind me in 10 minutes", said: now.addingTimeInterval(-12 * 60))
        relay.add("mom", "Call mom in 2 hours", said: now.addingTimeInterval(-(2 * 3600 + 5 * 60)))
        relay.add("sam", "Call Sam at \(spoken(fiveAgo))", said: fiveAgo.addingTimeInterval(-10 * 60))
        let inbox = try await connected()
        await inbox.check(.checkNow)
        let car = try task(startingWith: "Move the car")
        let mom = try task(startingWith: "Call mom")
        let sam = try task(startingWith: "Call Sam")
        XCTAssertEqual(try XCTUnwrap(car.reminderDate).timeIntervalSince(now), -120, accuracy: 2, "said + 10 min")
        XCTAssertEqual(try XCTUnwrap(mom.dueDate).timeIntervalSince(now), -300, accuracy: 61, "said + 2 h")
        XCTAssertEqual(sam.dueDate, fiveAgo)

        let planNow = Date()
        let arrivals = NotificationPlan.arrivals(now: planNow, defaults: defaults)
        XCTAssertEqual(Set(arrivals.keys), [car.id, mom.id, sam.id], "each capture's task, with when it was said")
        let items = [car, mom, sam].map { NotificationPlan.Item($0, now: planNow) }
        let plan = NotificationPlan.make(tasks: items, now: planNow, arrivals: arrivals)
        for made in [car, mom, sam] {
            let request = try XCTUnwrap(plan.requests.first { $0.taskID == made.id }, "\(made.title) goes off")
            XCTAssertEqual(request.triggerDate, planNow, "\(made.title): on arrival")
        }
        XCTAssertEqual(plan.requests.first { $0.taskID == car.id }?.kind, .reminder)
        XCTAssertEqual(plan.requests.first { $0.taskID == mom.id }?.kind, .overdue)

        let ledger = NotificationPlan.prunedLedger(Set(plan.requests.compactMap(\.ledgerKey)), now: planNow)
        let again = NotificationPlan.make(tasks: items, now: planNow.addingTimeInterval(5), alreadyScheduled: ledger,
                                          arrivals: arrivals)
        XCTAssertTrue(again.requests.isEmpty, "once: the next reschedule finds them announced")
        XCTAssertTrue(NotificationPlan.make(tasks: items, now: planNow).requests.isEmpty,
                      "the same tasks without their arrival (typed late, or another device's import): nothing, as before")
    }

    /// Round 3, finding 1: a capture's reminder still ahead when it arrives keeps its time.
    func testACapturesReminderStillAheadKeepsItsTime() async throws {
        let said = Date().addingTimeInterval(-3 * 60)
        relay.add("car", "Move the car, remind me in 10 minutes", said: said)
        let inbox = try await connected()
        await inbox.check(.checkNow)
        let car = try task(startingWith: "Move the car")
        let planNow = Date()
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(car, now: planNow)], now: planNow,
                                         arrivals: NotificationPlan.arrivals(now: planNow, defaults: defaults))
        let request = try XCTUnwrap(plan.requests.first { $0.taskID == car.id })
        XCTAssertEqual(request.kind, .reminder)
        XCTAssertEqual(request.triggerDate.timeIntervalSince(said), 600, accuracy: 1, "at its moment, seven minutes on")
    }

    /// Round 3, finding 1: a capture said and taken in the same minute is planned as if typed then: nothing fell due
    /// between the words and their arrival, so nothing goes off on arrival.
    func testACaptureSaidAndTakenInTheSameMinuteIsPlannedAsIfTyped() async throws {
        let now = Date()
        let thisMinute = minute(now)
        let said = thisMinute.addingTimeInterval(now.timeIntervalSince(thisMinute) / 2)
        relay.add("car", "Move the car, remind me in 10 minutes", said: said)
        relay.add("sam", "Call Sam at \(spoken(thisMinute))", said: said)
        let inbox = try await connected()
        await inbox.check(.checkNow)
        let planNow = Date()
        let items = try tasks().map { NotificationPlan.Item($0, now: planNow) }
        XCTAssertEqual(items.count, 2)
        let withArrivals = NotificationPlan.make(tasks: items, now: planNow,
                                                 arrivals: NotificationPlan.arrivals(now: planNow, defaults: defaults))
        XCTAssertEqual(withArrivals, NotificationPlan.make(tasks: items, now: planNow), "as if typed")
        let car = try task(startingWith: "Move the car")
        let request = try XCTUnwrap(withArrivals.requests.first { $0.taskID == car.id })
        XCTAssertEqual(request.triggerDate.timeIntervalSince(said), 600, accuracy: 1)
    }

    // MARK: The Keychain

    func testTheKeyIsKeptInTheKeychainForThisDeviceOnly() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["HITLIST_UNSIGNED"] != nil, "unsigned builds have no keychain access")
        let store = KeychainInboxKey(account: "xctest-\(UUID().uuidString)")
        defer { store.remove() }
        XCTAssertEqual(store.read(), .notFound)
        try store.save("first-key-0123456789")
        try store.save("second-key-0123456789")
        XCTAssertEqual(store.read(), .found("second-key-0123456789"), "a new key replaces the old")
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: KeychainInboxKey.service,
                                    kSecAttrAccount as String: store.account,
                                    kSecReturnAttributes as String: true]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        var attributes: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &attributes), errSecSuccess)
        let accessible = (attributes as? [String: Any])?[kSecAttrAccessible as String] as? String
        XCTAssertEqual(accessible, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual(KeychainInboxKey().account, store.account, "each store's key is its own")
        defer { store.removeDeviceID() }
        XCTAssertEqual(store.readDeviceID(), .notFound)
        try store.saveDeviceID("Mac-1A2B3C4D")
        var idQuery = query
        idQuery[kSecAttrService as String] = KeychainInboxKey.deviceService
        var idAttributes: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(idQuery as CFDictionary, &idAttributes), errSecSuccess)
        XCTAssertEqual((idAttributes as? [String: Any])?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String, "the id never travels either")
        store.remove()
        XCTAssertEqual(store.read(), .notFound)
        XCTAssertEqual(store.readDeviceID(), .found("Mac-1A2B3C4D"), "Disconnect takes the key, never the id")
        XCTAssertEqual(StreamInboxKeyRead(status: errSecInteractionNotAllowed, data: nil), .unavailable(errSecInteractionNotAllowed),
                       "a locked Keychain is not a missing key")
    }

    // MARK: Review of 18e36cb8

    /// Finding 1: a capture said at 22:30 and taken at 07:45 means "tomorrow" as of 22:30.
    func testACaptureIsReadAsOfWhenItWasSaid() async throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let lastNight = today.addingTimeInterval(-90 * 60)
        // Taken at 07:45, whenever the test runs: a time said more than a day before it reached the relay isn't believed
        // (`InboxItem.saidWithin`), so an arrival of "now" failed this test every evening after 22:30 (2026-11-23).
        relay.add("late", "Call the dentist tomorrow at 9am", at: today.addingTimeInterval(7.75 * 3_600), said: lastNight)
        relay.add("ahead", "Buy milk tomorrow", said: Date().addingTimeInterval(3 * 86_400))
        let inbox = try await connected()
        await inbox.check(.checkNow)
        XCTAssertEqual(try task("Call the dentist").dueDate, calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today),
                       "tomorrow, as of the evening it was said: today")
        XCTAssertEqual(try task("Buy milk").dueDate.map(calendar.startOfDay), calendar.date(byAdding: .day, value: 1, to: today),
                       "a time ahead of now is read as now")
    }

    /// Finding 3: the relay's own trouble (an answer it couldn't read, a webhook body it couldn't read, a sign-in it can't
    /// renew) is said on the status line while connected, not only behind the gesture.
    func testTheRelaysTroubleIsSaidOnTheStatusLine() async throws {
        let inbox = try await connected()
        XCTAssertNil(inbox.relayTrouble)
        relay.setStream(connected: true, approvedAt: Date(), lastPollAt: Date(),
                        lastError: "Stream's answer couldn't be read: the relay found no list of interactions in it.")
        await inbox.refreshStatus()
        let trouble = try XCTUnwrap(inbox.relayTrouble)
        XCTAssertTrue(trouble.contains("couldn't be read"), trouble)
        let line = StreamRingWords.status(problem: nil, relayTrouble: trouble, source: .everyMinute, lastCapture: nil,
                                          addedToday: 0, wake: nil, now: Date())
        XCTAssertTrue(line.contains("couldn't be read"), line)
        relay.setStream(connected: true, approvedAt: Date(), lastPollAt: Date(), lastError: nil, refreshable: false)
        await inbox.refreshStatus()
        XCTAssertEqual(inbox.relayTrouble, StreamRingWords.notRenewable)
        relay.setStream(connected: false, approvedAt: Date(), lastPollAt: Date())
        relay.setWebhook(result: "invalid")
        await inbox.refreshStatus()
        XCTAssertEqual(inbox.relayTrouble, StreamRingWords.webhookUnreadable)
    }

    /// Finding 8: the rule is the relay's, one for every device; the switch writes it there, and every claim brings it.
    func testTheRuleLivesOnTheRelayForEveryDevice() async throws {
        let mac = try await connected()
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".phone"))
        defer { otherDefaults.removePersistentDomain(forName: suite + ".phone") }
        let otherContainer = ModelContainerFactory.preview()
        let phone = StreamInbox(container: otherContainer, defaults: otherDefaults, keyStore: MemoryInboxKey(),
                                client: relay.client, storeIsReal: { true }, log: { _, _ in })
        _ = await phone.connect(linkText: relay.link, checkAfter: false)
        let written = await mac.setOnlyStartingWithTask(true)
        XCTAssertNil(written)
        XCTAssertTrue(mac.onlyStartingWithTask)
        XCTAssertEqual(relay.settings.onlyStartingWithTask, true, "kept by the relay")
        XCTAssertFalse(phone.onlyStartingWithTask, "the iPhone hasn't asked yet")
        relay.add("p", "Remember where I parked")
        relay.add("t", "Task: buy stamps")
        await phone.check(.checkNow)
        XCTAssertTrue(phone.onlyStartingWithTask, "the claim brought the relay's rule")
        XCTAssertEqual(try otherContainer.mainContext.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Buy stamps"],
                       "and the iPhone follows it at once")
    }

    /// George, 2026-11-23: "Jarvis and Tars as selectable wake words instead of only Task". Chosen on the relay, for every
    /// device; the last one stays; the rule's switch never writes the words back; and what the relay hands over for
    /// "TARS, water the ferns" ("Task: water the ferns") is added under the rule.
    func testWakeWordsAreChosenOnTheRelay() async throws {
        let inbox = try await connected()
        XCTAssertEqual(inbox.chosenWakeWords, [.task], "Task until others are chosen")
        let jarvis = await inbox.setWakeWord(.jarvis, on: true)
        let tars = await inbox.setWakeWord(.tars, on: true)
        let task = await inbox.setWakeWord(.task, on: false)
        XCTAssertNil(jarvis ?? tars ?? task)
        XCTAssertEqual(inbox.chosenWakeWords, [.jarvis, .tars])
        XCTAssertEqual(relay.settings.wakeWords, [.jarvis, .tars], "kept by the relay")
        XCTAssertEqual(StreamInboxSettings(defaults: defaults).wakeWords, [.jarvis, .tars], "and remembered here")
        _ = await inbox.setWakeWord(.jarvis, on: false)
        let last = await inbox.setWakeWord(.tars, on: false)
        XCTAssertNil(last)
        XCTAssertEqual(relay.settings.wakeWords, [.tars], "the last word stays")
        XCTAssertEqual(inbox.chosenWakeWords, [.tars])
        _ = await inbox.setOnlyStartingWithTask(true)
        XCTAssertEqual(relay.settings, InboxSettings(onlyStartingWithTask: true, wakeWords: [.tars]),
                       "the rule's switch sends the rule only")
        relay.add("w", "Task: water the ferns")
        relay.add("p", "Remember where I parked")
        await inbox.check(.checkNow)
        XCTAssertEqual(try tasks().map(\.title), ["Water the ferns"])
    }

    /// Round 37, brief 179 (finding 3): a wake word's switch never undoes another device's. Jarvis switched on at the
    /// iPhone, then TARS at the Mac, whose last copy of the list is from before Jarvis: the relay keeps all three. The
    /// list is built from what the relay says at the moment of the tap; a relay that can't be asked changes nothing,
    /// and the page says why.
    func testAWakeWordsSwitchNeverUndoesAnotherDevices() async throws {
        let mac = try await connected()
        let phoneDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".phone"))
        defer { phoneDefaults.removePersistentDomain(forName: suite + ".phone") }
        let phone = StreamInbox(container: ModelContainerFactory.preview(), defaults: phoneDefaults, keyStore: MemoryInboxKey(),
                                client: relay.client, storeIsReal: { true }, log: { _, _ in })
        _ = await phone.connect(linkText: relay.link, checkAfter: false)
        _ = await mac.setOnlyStartingWithTask(true)
        await phone.check(.checkNow)
        XCTAssertEqual(mac.chosenWakeWords, [.task])
        XCTAssertEqual(phone.chosenWakeWords, [.task])

        let jarvis = await phone.setWakeWord(.jarvis, on: true)
        XCTAssertNil(jarvis)
        XCTAssertEqual(mac.chosenWakeWords, [.task], "the Mac hasn't asked since")
        let tars = await mac.setWakeWord(.tars, on: true)
        XCTAssertNil(tars)
        XCTAssertEqual(relay.settings.wakeWords, [.task, .jarvis, .tars], "the iPhone's Jarvis stays")
        XCTAssertEqual(mac.chosenWakeWords, [.task, .jarvis, .tars])

        // Off works the same way: the iPhone (still [Task, Jarvis] here) turns Task off and TARS stays.
        let task = await phone.setWakeWord(.task, on: false)
        XCTAssertNil(task)
        XCTAssertEqual(relay.settings.wakeWords, [.jarvis, .tars])

        // Already as asked on the relay: nothing is written.
        let writes = relay.requests.filter { $0.path == InboxAPI.Endpoint.settings.rawValue }.count
        let already = await mac.setWakeWord(.jarvis, on: true)
        XCTAssertNil(already)
        XCTAssertEqual(relay.requests.filter { $0.path == InboxAPI.Endpoint.settings.rawValue }.count, writes)
        XCTAssertEqual(mac.chosenWakeWords, [.jarvis, .tars], "but this device now shows the relay's list")

        // The relay can't be asked: the switch doesn't move, and the problem is said.
        relay.isDown = true
        let down = await mac.setWakeWord(.task, on: true)
        XCTAssertEqual(down, .unreachable)
        XCTAssertEqual(mac.chosenWakeWords, [.jarvis, .tars])
        relay.isDown = false
        XCTAssertEqual(relay.settings.wakeWords, [.jarvis, .tars])
    }

    /// Round 37, brief 179 (item 4): a check that finds this device isn't connected any more (its address gone from the
    /// settings, as a Debug run on the real settings did to George's Mac in round 36's review) says so at once: the page
    /// shows the link's field again and nothing stays armed, not "Connected" until the next launch.
    func testACheckThatFindsThisDeviceNotConnectedSaysSoAtOnce() async throws {
        let inbox = try await connected()
        await inbox.check(.checkNow)
        defaults.removeObject(forKey: StreamInboxSettings.originKey)
        let result = await inbox.check(.checkNow)
        XCTAssertFalse(result.ran)
        XCTAssertFalse(inbox.isConnected, "the page shows the link's field again")
        XCTAssertNil(inbox.origin)
        XCTAssertNil(inbox.link)
        XCTAssertNil(inbox.relayStatus)
    }

    /// Finding 9: a Keychain that can't be read yet (before the first unlock after a restart) is not a missing key.
    func testALockedKeychainIsNotADisconnect() async throws {
        final class LockedOnce: StreamInboxKeyStore {
            var locked = true
            let key: String
            init(_ key: String) { self.key = key }
            func read() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : .found(key) }
            func save(_ key: String) throws {}
            func remove() {}
            func readDeviceID() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : .found("Mac-LOCKED") }
            func saveDeviceID(_ id: String) throws {}
        }
        let keys = LockedOnce(relay.key)
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        relay.add("a", "Buy milk")
        let locked = await inbox.check(.checkNow)
        XCTAssertEqual(locked.problem, .keyUnavailable)
        XCTAssertTrue(inbox.isConnected, "the relay isn't forgotten")
        XCTAssertNotNil(defaults.string(forKey: StreamInboxSettings.originKey))
        XCTAssertFalse(StreamInboxProblem.keyUnavailable.words.isEmpty)
        keys.locked = false
        let unlocked = await inbox.check(.checkNow)
        XCTAssertEqual(unlocked.added, 1)
    }

    /// Minor: a check in the background (a cold launch for a push or a refresh) doesn't spend its seconds on the relay's
    /// status.
    func testABackgroundCheckDoesNotAskForTheStatus() async throws {
        let inbox = try await connected(active: false)
        let before = relay.requests.count
        relay.add("a", "Buy milk")
        await inbox.check(.launch)
        let paths = relay.requests.dropFirst(before).map(\.path)
        XCTAssertFalse(paths.contains(InboxAPI.Endpoint.status.rawValue), "\(paths)")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
    }

    // MARK: Wake-ups

    func testThePushTokenTravelsWithEachClaim() async throws {
        let inbox = try await connected(pushEnvironment: .production)
        StreamInbox.pushTokenArrived(Data([0xAB, 0x12, 0x00, 0xFF]), defaults: defaults)
        await inbox.check(.checkNow)
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        let push = try XCTUnwrap(claim.json["push"] as? [String: String])
        XCTAssertEqual(push["token"], "ab1200ff")
        XCTAssertEqual(push["environment"], "production", "the push service the build's signed profile names")
        #if os(macOS)
        XCTAssertEqual(push["platform"], "macOS")
        #else
        XCTAssertTrue(["iOS", "iPadOS"].contains(push["platform"] ?? ""))
        #endif
    }

    /// A wake-up push (`{"hitlist":{"inbox":1}}`) runs one check and answers only once it has finished; a push for
    /// anything else (CloudKit's, the engine's) isn't the inbox's.
    func testAWakePushRunsOneCheckAndAnswersAfterIt() async throws {
        XCTAssertTrue(StreamInbox.isWakePush(["aps": ["content-available": 1], "hitlist": ["inbox": 1]]))
        XCTAssertFalse(StreamInbox.isWakePush(["aps": ["content-available": 1], "ck": ["ce": 1]]), "CloudKit's push")
        XCTAssertFalse(StreamInbox.isWakePush(["aps": ["content-available": 1]]))
        relay.add("a", "Buy milk")
        let inbox = try await connected()
        let claims = relay.requests.filter { $0.path == InboxAPI.Endpoint.claim.rawValue }.count
        let first = await inbox.handleWakePush()
        XCTAssertEqual(first, .newData)
        XCTAssertEqual(relay.requests.filter { $0.path == InboxAPI.Endpoint.claim.rawValue }.count, claims + 1, "one check")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"], "made before the handler answered")
        let second = await inbox.handleWakePush()
        XCTAssertEqual(second, .noData, "nothing more waited")
        relay.isDown = true
        let third = await inbox.handleWakePush()
        XCTAssertEqual(third, .failed)
    }

    // MARK: Round 3

    /// Finding 2: a wake-up's handler answers within its limit even behind a check already under way (one a CloudKit
    /// wake started on a weak signal): the wait for that check counts inside the limit, not before it.
    func testAWakeUpAnswersWithinItsLimitBehindASlowCheck() async throws {
        let inbox = try await connected()
        inbox.wakeLimit = .milliseconds(300)
        relay.delay = 0.8
        let before = claims
        let slow = Task { await inbox.check(.checkNow) }
        let underWay = await eventually { self.claims == before + 1 }
        XCTAssertTrue(underWay, "the slow check has claimed")
        let started = Date()
        let answer = await inbox.handleWakePush()
        let took = Date().timeIntervalSince(started)
        XCTAssertLessThan(took, 0.7, "answered at its limit, not after the slow check (\(took) s)")
        XCTAssertEqual(answer, .noData)
        relay.delay = 0
        _ = await slow.value
        let settled = await eventually(5) { self.claims == before + 2 && !inbox.isChecking }
        XCTAssertTrue(settled, "the wake-up's own check still ran, after the slow one")
    }

    /// Finding 2, the Mac: a wake-up (`checkSoon(.wakePush)`) runs a check of its own after the one under way instead of
    /// joining it: that one claimed before the capture arrived.
    func testAWakeUpNeverJoinsACheckAlreadyUnderWay() async throws {
        let inbox = try await connected()
        relay.delay = 0.4
        let before = claims
        let first = Task { await inbox.check(.checkNow) }
        let claimed = await eventually { self.claims == before + 1 }
        XCTAssertTrue(claimed)
        relay.add("late", "Buy milk")
        inbox.checkSoon(.wakePush)
        _ = await first.value
        relay.delay = 0
        let own = await eventually(5) { self.claims == before + 2 && !inbox.isChecking }
        XCTAssertTrue(own, "the wake-up's own claim, after the first check's")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
    }

    /// Finding 4, the iPhone: an ack that fails is handed to iOS as a background upload (once while it is in flight),
    /// which iOS finishes after the app is suspended or quit; its success takes exactly its ids out of those waiting to
    /// be acked. Until then the next check still sends them first, and a capture offered again is never added twice.
    func testAnAckThatFailsGoesAgainAsABackgroundUpload() async throws {
        final class Recording: StreamInboxAckSender {
            var sent: [[String]] = []
            func send(ids: [String], link: InboxLink) { sent.append(ids) }
        }
        let iOS = Recording()
        relay.add("a", "Buy milk")
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                storeIsReal: { true }, ackSender: iOS, log: { _, _ in })
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        relay.acksFail = true
        await inbox.check(.checkNow)
        XCTAssertEqual(iOS.sent, [["a"]], "the failed ack, handed to iOS")
        let settings = StreamInboxSettings(defaults: defaults)
        XCTAssertEqual(settings.unackedIDs, ["a"], "and still sent first by the next check until it lands")
        await inbox.check(.checkNow)
        XCTAssertEqual(iOS.sent, [["a"]], "not again while iOS has it")
        // iOS delivered it while the app was suspended.
        relay.acksFail = false
        _ = try await relay.client.ack(ids: ["a"], link: XCTUnwrap(inbox.link))
        settings.ackFinished(["a"], delivered: true)
        XCTAssertEqual(settings.unackedIDs, [])
        XCTAssertEqual(settings.ackSending, [])
        relay.add("b", "Buy bread")
        let before = relay.requests.count
        await inbox.check(.checkNow)
        XCTAssertEqual(relay.requests.dropFirst(before).first?.path, InboxAPI.Endpoint.claim.rawValue, "nothing left to ack first")
        XCTAssertEqual(try tasks().map(\.title), ["Buy bread", "Buy milk"], "each once")
        XCTAssertEqual(relay.waitingIDs, [])
    }

    /// Finding 3a: the push service a token belongs to is read from the build's signed entitlement, not from whether
    /// it is a Debug build: a Release build signed for development (an Xcode Run in Release, as George's speed probes
    /// are) has a development token, and the relay sent it to the wrong service.
    func testThePushServiceIsReadFromTheSignedProfile() {
        func profile(_ entitlements: String) -> Data {
            var data = Data([0x30, 0x82, 0x0F, 0x1A, 0x06, 0x09, 0x2A, 0x86])  // the signature's wrapper around the plist
            data.append(Data("""
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict><key>Name</key><string>HITList</string>\
                <key>Entitlements</key><dict>\(entitlements)</dict></dict></plist>
                """.utf8))
            data.append(Data([0x00, 0xA0, 0x82, 0x0B, 0xFF]))
            return data
        }
        let phoneDevelopment = profile("<key>aps-environment</key><string>development</string>")
        let macDevelopment = profile("<key>com.apple.developer.aps-environment</key><string>development</string>")
        let production = profile("<key>aps-environment</key><string>production</string>")
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: phoneDevelopment, isSimulator: false), .development)
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: macDevelopment, isSimulator: false), .development)
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: production, isSimulator: false), .production)
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: nil, isSimulator: false), .production,
                       "TestFlight and the App Store carry no profile")
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: Data("not a profile".utf8), isSimulator: false), .production)
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: profile(""), isSimulator: false), .production, "no push entitlement")
        XCTAssertEqual(StreamInbox.pushEnvironment(profile: nil, isSimulator: true), .development, "the simulator's tokens")
    }

    /// Finding 3b: "wakes this iPhone when you speak" only once Apple has taken a push for this device; a registered
    /// token alone is "wake-ups not confirmed yet"; a refused one says why.
    func testTheStatusLineSaysWakeUpsOnlyOnceAppleTookOne() async throws {
        relay.pushConfigured = true
        let inbox = try await connected()
        StreamInbox.pushTokenArrived(Data(repeating: 0xAB, count: 32), defaults: defaults)
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.wakeWords(for: "iPhone"), StreamRingWords.wakeUnconfirmed, "registered, never woken")
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), okAt: Date().addingTimeInterval(-120))
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.wakeWords(for: "iPhone"), StreamRingWords.wakeOn("iPhone"), "Apple took one two minutes ago")
        let refused = "Apple refused its push token at both of its push services (BadDeviceToken); it isn't woken until HITList on it gives a new one."
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), error: refused, refused: true)
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.wakeWords(for: "iPhone"), StreamRingWords.wakeTrouble("iPhone", refused))
    }

    // MARK: Round 37: no clock at rest (brief 179, finding 4)

    /// A clock the test moves: the inbox's `clock` reads it, and its minute's look sleeps on it. Used on the main actor
    /// only, as the inbox is.
    private final class ManualTime: @unchecked Sendable {
        var now = Date()
        private var sleepers: [(until: Date, wake: CheckedContinuation<Void, Never>)] = []

        @MainActor
        func sleep(_ duration: Duration) async {
            let until = now.addingTimeInterval(TimeInterval(duration.components.seconds))
            await withCheckedContinuation { sleepers.append((until, $0)) }
        }

        /// Moves on by `seconds`, waking each sleeper as its time comes, and letting a look that was due finish its check.
        @MainActor
        func pass(_ seconds: TimeInterval, _ inbox: StreamInbox) async {
            let end = now.addingTimeInterval(seconds)
            while let next = sleepers.map(\.until).min(), next <= end {
                now = next
                let looks = inbox.nextLookAt.map { $0 <= next } ?? false
                let due = sleepers.filter { $0.until <= next }
                sleepers.removeAll { $0.until <= next }
                due.forEach { $0.wake.resume() }
                if looks {
                    let end = Date().addingTimeInterval(5)
                    // The check has ended, and the look it armed (if any) is asleep on this clock: its task starts a
                    // moment after the check arms it, and a pass that looked before then would miss it.
                    while inbox.lastCheckedAt != next || inbox.isChecking
                            || inbox.nextLookAt.map({ due in !sleepers.contains { $0.until == due } }) == true,
                          Date() < end {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            now = end
        }

        /// Wakes whatever still sleeps, so no continuation is left behind.
        @MainActor
        func release() {
            sleepers.forEach { $0.wake.resume() }
            sleepers = []
        }
    }

    private func timed(_ time: ManualTime) async throws -> StreamInbox {
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                clock: { time.now }, storeIsReal: { true }, sleep: { await time.sleep($0) },
                                log: { [weak self] line, _ in self?.logged.append(line) })
        let problem = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(problem)
        return inbox
    }

    /// Wake-ups that work (the relay has a push key, a token of this device, and Apple took a push for it): a day of
    /// nothing costs no request, and a capture comes by the wake-up.
    func testWhileWakeUpsWorkADayOfNothingCostsNoRequest() async throws {
        let time = ManualTime()
        defer { time.release() }
        relay.pushConfigured = true
        let inbox = try await timed(time)
        StreamInbox.pushTokenArrived(Data(repeating: 0xAB, count: 32), defaults: defaults)
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), okAt: time.now.addingTimeInterval(-120))
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.wakeState?.wakeUpsWork, true)
        XCTAssertNil(inbox.nextLookAt, "nothing armed")
        let before = relay.requests.count
        await time.pass(86_400, inbox)
        XCTAssertEqual(relay.requests.count, before, "a day of nothing: no request")
        relay.add("a", "Buy milk")
        let woken = await inbox.handleWakePush()
        XCTAssertEqual(woken, .newData)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
        XCTAssertNil(inbox.nextLookAt, "and still nothing armed after it")
    }

    /// Wake-ups not known to work (no push key at the relay, no token, never one taken, Apple refused it): one look a
    /// minute, armed again by each check that ends, so a capture is taken within the minute; it stops the moment a claim
    /// says wake-ups work, and starts again when they stop.
    func testWhileWakeUpsAreNotKnownACaptureIsTakenWithinTheMinute() async throws {
        let time = ManualTime()
        defer { time.release() }
        let inbox = try await timed(time)
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60), "no push key at the relay: a minute's look")
        relay.add("a", "Buy milk")
        let before = claims
        await time.pass(59, inbox)
        XCTAssertEqual(claims, before, "not before its minute")
        await time.pass(1, inbox)
        XCTAssertEqual(claims, before + 1)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"], "taken within the minute")
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60), "armed again by the check that ended")

        // Another check meanwhile (Check now, 30 s on): the next look is a minute after it, not two looks.
        await time.pass(30, inbox)
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60))
        await time.pass(60, inbox)
        XCTAssertEqual(claims, before + 3, "one look, a minute after Check now")

        // The relay has its key and a token, never a push taken: still looking.
        relay.pushConfigured = true
        StreamInbox.pushTokenArrived(Data(repeating: 0xCD, count: 32), defaults: defaults)
        await time.pass(60, inbox)
        XCTAssertNotNil(inbox.nextLookAt, "registered, not confirmed")
        // Apple takes one: the next claim says so, and the look stops.
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), okAt: time.now)
        await time.pass(60, inbox)
        XCTAssertNil(inbox.nextLookAt, "stopped the moment a claim said wake-ups work")
        let quiet = relay.requests.count
        await time.pass(86_400, inbox)
        XCTAssertEqual(relay.requests.count, quiet)

        // Apple refuses the token: the next check (any event) starts the look again.
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), error: "Apple refused its push token (BadDeviceToken).", refused: true)
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60))

        // A check that finds this device not connected any more (its address gone) leaves nothing armed (item 4).
        defaults.removeObject(forKey: StreamInboxSettings.originKey)
        await inbox.check(.checkNow)
        XCTAssertFalse(inbox.isConnected)
        XCTAssertNil(inbox.nextLookAt, "nothing armed once it isn't connected")
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNotNil(inbox.nextLookAt, "connected again: wake-ups not known yet")
        inbox.disconnect()
        XCTAssertNil(inbox.nextLookAt, "nothing armed once disconnected")
        let gone = relay.requests.count
        await time.pass(3_600, inbox)
        XCTAssertEqual(relay.requests.count, gone)
    }

    /// With no clock, each event asks: the network coming back, the Mac waking, a new push token from the system (at
    /// once, so the relay never keeps a dead one; the same token again asks nothing).
    func testEventsAskWhenNothingTicks() async throws {
        let time = ManualTime()
        defer { time.release() }
        relay.pushConfigured = true
        let inbox = try await timed(time)
        StreamInbox.pushTokenArrived(Data(repeating: 0xAB, count: 32), defaults: defaults)
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), okAt: time.now)
        await inbox.check(.checkNow)
        XCTAssertNil(inbox.nextLookAt)

        var before = claims
        inbox.pushTokenArrived(String(repeating: "ab", count: 32))
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(claims, before, "the token it had: nothing to tell the relay")
        inbox.pushTokenArrived(String(repeating: "ef", count: 32))
        var asked = await eventually { self.claims == before + 1 && !inbox.isChecking }
        XCTAssertTrue(asked, "a new token goes to the relay at once")
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertEqual((claim.json["push"] as? [String: String])?["token"], String(repeating: "ef", count: 32))

        time.now = time.now.addingTimeInterval(120)
        before = claims
        inbox.networkChanged(online: false)
        inbox.networkChanged(online: true)
        asked = await eventually { self.claims == before + 1 && !inbox.isChecking }
        XCTAssertTrue(asked, "the network came back")

        time.now = time.now.addingTimeInterval(120)
        before = claims
        inbox.wokeFromSleep(after: .zero)
        asked = await eventually { self.claims == before + 1 && !inbox.isChecking }
        XCTAssertTrue(asked, "the Mac woke from sleep")
        XCTAssertNil(inbox.nextLookAt, "and nothing armed after any of them")
    }

    // MARK: Round 37, brief 179's review (REVIEW-1)

    /// Review finding 1, the reviewer's two devices: 10:00 the Mac claims X, saves it, its ack fails; 10:05 Disconnect
    /// and Connect on the Mac (and Connect's own check); after the relay's hour the iPhone claims. X is never a second
    /// task: the Mac keeps its id through Disconnect and Connect, and what it handled but couldn't ack is sent first.
    func testADisconnectAndConnectOnOneDeviceNeverLetsAnotherAddItsCaptureAgain() async throws {
        let mac = try await connected()
        let phoneDefaults = try XCTUnwrap(UserDefaults(suiteName: suite + ".phone"))
        defer { phoneDefaults.removePersistentDomain(forName: suite + ".phone") }
        let phoneContainer = ModelContainerFactory.preview()
        let phone = StreamInbox(container: phoneContainer, defaults: phoneDefaults, keyStore: MemoryInboxKey(),
                                client: relay.client, storeIsReal: { true }, log: { _, _ in })
        _ = await phone.connect(linkText: relay.link, checkAfter: false)
        relay.add("x", "Buy milk")
        relay.acksFail = true
        let first = await mac.check(.checkNow)
        XCTAssertEqual(first.added, 1)
        relay.acksFail = false
        let macID = mac.deviceID
        mac.disconnect()
        _ = await mac.connect(linkText: relay.link, checkAfter: false)
        XCTAssertEqual(mac.deviceID, macID, "the id is the device's, not the connection's")
        await mac.check(.checkNow)
        XCTAssertEqual(relay.waitingIDs, [], "the ack that failed went first")
        relay.passTime(61 * 60)
        let late = await phone.check(.checkNow)
        XCTAssertEqual(late.added, 0)
        XCTAssertEqual(try phoneContainer.mainContext.fetch(FetchDescriptor<TaskItem>()).count, 0, "never a second task")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
    }

    /// Review finding 1: a capture this device claimed and couldn't save when Disconnect and Connect happen comes back to
    /// it at once (its own claim), not after the relay's hour.
    func testACaptureClaimedAndNotSavedComesBackAtOnceAfterDisconnectAndConnect() async throws {
        relay.add("a", "Water the plants")
        var failing = true
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                storeIsReal: { true },
                                addTask: { text, now, context in
                                    if failing { return try Self.failingSave(text, in: context) }
                                    return try StreamInbox.addThroughQuickAdd(text, now, context)
                                },
                                log: { _, _ in })
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        let failed = await inbox.check(.checkNow)
        XCTAssertEqual(failed.failed, 1)
        inbox.disconnect()
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        failing = false
        let again = await inbox.check(.checkNow)
        XCTAssertEqual(again.added, 1, "offered again to this device now")
        XCTAssertEqual(try tasks().map(\.title), ["Water the plants"])
    }

    /// Review finding 4: a push token kept in settings a backup or Migration Assistant carried is the old device's. A
    /// Connect that found no key on this device drops it, so the new device never claims with it; a token this process
    /// heard is kept.
    func testARestoredDeviceNeverClaimsWithTheOldDevicesPushToken() async throws {
        let old = String(repeating: "5a", count: 32)
        defaults.set(old, forKey: StreamInboxSettings.pushTokenKey)
        let inbox = try await connected()
        await inbox.check(.checkNow)
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertNil(claim.json["push"] as? [String: String], "the old device's token isn't sent")
        XCTAssertNil(defaults.string(forKey: StreamInboxSettings.pushTokenKey), "nor kept")

        let mine = String(repeating: "6b", count: 32)
        inbox.disconnect()
        inbox.pushTokenArrived(mine)
        _ = await inbox.connect(linkText: relay.link, checkAfter: false)
        await inbox.check(.checkNow)
        let next = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertEqual((next.json["push"] as? [String: String])?["token"], mine, "a token this process heard is kept")
    }

    /// Wake-ups that work, set up on a timed inbox: a push key, this device's token, a push Apple took.
    private func working(_ time: ManualTime) async throws -> StreamInbox {
        relay.pushConfigured = true
        let inbox = try await timed(time)
        StreamInbox.pushTokenArrived(Data(repeating: 0xAB, count: 32), defaults: defaults)
        relay.setWake(device: try XCTUnwrap(inbox.deviceID), okAt: time.now.addingTimeInterval(-120))
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.wakeState?.wakeUpsWork, true)
        XCTAssertNil(inbox.nextLookAt)
        return inbox
    }

    /// Review finding 2a: wake-ups work, a capture arrives, the relay wakes the Mac and its claim gets a 503. A capture
    /// may be waiting: one look is armed, and takes it when the relay answers.
    func testACheckThatGotNoAnswerArmsALookWhileWakeUpsWork() async throws {
        let time = ManualTime()
        defer { time.release() }
        let inbox = try await working(time)
        relay.add("a", "Buy milk")
        relay.claimsFail = 503
        let woken = await inbox.handleWakePush()
        XCTAssertEqual(woken, .failed)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60), "something is pending: a look in a minute")
        relay.claimsFail = nil
        await time.pass(60, inbox)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
        XCTAssertNil(inbox.nextLookAt, "answered: nothing armed again")
    }

    /// Review finding 2, bounded: a relay that stays down costs a minute, then five, then every fifteen: 97 claims in
    /// the day after the first failure; nothing while the network is gone (its return asks); nothing once it answers.
    func testADeadRelayCostsABoundedNumberOfRequestsADay() async throws {
        let time = ManualTime()
        defer { time.release() }
        let inbox = try await working(time)
        relay.claimsFail = 503
        await inbox.check(.checkNow)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60))
        let before = claims
        await time.pass(60, inbox)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(300), "then five minutes")
        await time.pass(300, inbox)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(900), "then fifteen")
        await time.pass(86_400 - 360, inbox)
        XCTAssertEqual(claims - before, 97, "a minute, five, then every fifteen for the rest of the day")

        // The network goes: nothing is armed; its return asks at once, and the relay's answer ends the looks.
        inbox.networkChanged(online: false)
        XCTAssertNil(inbox.nextLookAt, "no look while the network is gone")
        let gone = claims
        await time.pass(3_600, inbox)
        XCTAssertEqual(claims, gone)
        relay.claimsFail = nil
        inbox.networkChanged(online: true)
        let asked = await eventually { self.claims == gone + 1 && !inbox.isChecking }
        XCTAssertTrue(asked)
        XCTAssertNil(inbox.nextLookAt, "answered, and wake-ups work: nothing armed")
    }

    /// Review finding 2b: the Mac wakes at 07:00:00; at +3 s its check finds no network; at +6 s the network is back.
    /// The gap opens only from a check that got the relay's answer, so the network's return checks.
    func testACheckThatGotNoAnswerNeverHoldsBackTheNext() async throws {
        let time = ManualTime()
        defer { time.release() }
        let inbox = try await working(time)
        time.now = time.now.addingTimeInterval(3_600)
        relay.add("a", "Buy milk")
        relay.isDown = true
        let before = claims
        inbox.wokeFromSleep(after: .zero)
        let failed = await eventually { self.claims == before + 1 && !inbox.isChecking }
        XCTAssertTrue(failed)
        XCTAssertEqual(inbox.problem, .unreachable)
        time.now = time.now.addingTimeInterval(3)
        relay.isDown = false
        inbox.networkChanged(online: false)
        inbox.networkChanged(online: true)
        let asked = await eventually { self.claims == before + 2 && !inbox.isChecking }
        XCTAssertTrue(asked, "the network's return checks, 3 s after a check that got no answer")
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])

        // A check that got the relay's answer does open the gap: an automatic one 5 s on is left out.
        time.now = time.now.addingTimeInterval(5)
        let skipped = await inbox.check(.cameForward)
        XCTAssertFalse(skipped.ran)
    }

    /// Review, tests that would not fail: the key-gone branch clears the look. The Keychain locked at launch (a look,
    /// wake-ups not known yet), then the key found missing: nothing stays armed.
    func testAKeyFoundMissingClearsTheLook() async throws {
        final class LockedThenGone: StreamInboxKeyStore {
            var locked = true
            func read() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : .notFound }
            func save(_ key: String) throws {}
            func remove() {}
            func readDeviceID() -> StreamInboxKeyRead { locked ? .unavailable(errSecInteractionNotAllowed) : .notFound }
            func saveDeviceID(_ id: String) throws {}
        }
        let time = ManualTime()
        defer { time.release() }
        let keys = LockedThenGone()
        defaults.set("https://\(relay.host)", forKey: StreamInboxSettings.originKey)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                clock: { time.now }, storeIsReal: { true }, sleep: { await time.sleep($0) }, log: { _, _ in })
        let locked = await inbox.check(.checkNow)
        XCTAssertEqual(locked.problem, .keyUnavailable)
        XCTAssertNotNil(inbox.nextLookAt, "a look while the Keychain is locked")
        keys.locked = false
        let gone = await inbox.check(.checkNow)
        XCTAssertFalse(gone.ran)
        XCTAssertFalse(inbox.isConnected)
        XCTAssertNil(inbox.nextLookAt, "the key's gone: nothing armed")
    }

    /// Review, tests that would not fail: a new token's check comes after a check already under way (that one claimed
    /// with the old token), never joined to it.
    func testANewTokensCheckComesAfterOneUnderWay() async throws {
        let inbox = try await connected()
        StreamInbox.pushTokenArrived(Data(repeating: 0x11, count: 32), defaults: defaults)
        relay.delay = 0.4
        let before = claims
        let first = Task { await inbox.check(.checkNow) }
        let underWay = await eventually { self.claims == before + 1 }
        XCTAssertTrue(underWay)
        let fresh = String(repeating: "22", count: 32)
        inbox.pushTokenArrived(fresh)
        _ = await first.value
        relay.delay = 0
        let own = await eventually(5) { self.claims == before + 2 && !inbox.isChecking }
        XCTAssertTrue(own, "its own claim, after the one under way")
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertEqual((claim.json["push"] as? [String: String])?["token"], fresh)
    }

    // MARK: Round 37, brief 179's second review

    /// A Connect that fails leaves the device as it found it: a restored device (an id and a token in its settings,
    /// nothing in the Keychain) whose first Connect fails at the id's Keychain item keeps no key, so its second Connect
    /// is fresh too and never claims under the old id or with the old token.
    func testAConnectThatFailsAtTheIDLeavesNoKeyBehind() async throws {
        final class IDSaveFailsOnce: StreamInboxKeyStore {
            var key: String?
            var deviceID: String?
            var failNext = true
            func read() -> StreamInboxKeyRead { key.map(StreamInboxKeyRead.found) ?? .notFound }
            func save(_ key: String) throws { self.key = key }
            func remove() { key = nil }
            func readDeviceID() -> StreamInboxKeyRead { deviceID.map(StreamInboxKeyRead.found) ?? .notFound }
            func saveDeviceID(_ id: String) throws {
                if failNext { failNext = false; throw KeychainInboxKey.Failure(status: errSecNotAvailable) }
                deviceID = id
            }
        }
        let old = String(repeating: "5a", count: 32)
        defaults.set("Mac-0919AAAA", forKey: StreamInboxSettings.deviceKey)
        defaults.set(old, forKey: StreamInboxSettings.pushTokenKey)
        let keys = IDSaveFailsOnce()
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: keys, client: relay.client,
                                storeIsReal: { true }, log: { _, _ in })
        let failed = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertEqual(failed, .keychain)
        XCTAssertFalse(inbox.isConnected)
        XCTAssertNil(keys.key, "no key left behind")
        let connected = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(connected)
        await inbox.check(.checkNow)
        let claim = try XCTUnwrap(relay.requests.last { $0.path == InboxAPI.Endpoint.claim.rawValue })
        XCTAssertNotEqual(claim.json["device"] as? String, "Mac-0919AAAA", "never the old device's id")
        XCTAssertNil(claim.json["push"] as? [String: String], "nor its token")
    }

    /// An answer that isn't the relay's (a Wi-Fi sign-in page, read as unreadable; a 404) is no answer: while wake-ups
    /// work a look is armed, the 1, 5, 15 spacing goes on, and no gap opens for the next check.
    func testAnAnswerThatIsNotTheRelaysIsNoAnswer() async throws {
        let time = ManualTime()
        defer { time.release() }
        let inbox = try await working(time)
        relay.claimsGetAPortal = true
        let portal = await inbox.check(.checkNow)
        XCTAssertEqual(portal.problem, .unreadable)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(60), "something may be pending")
        relay.claimsGetAPortal = false
        relay.claimsFail = 404
        await time.pass(60, inbox)
        XCTAssertEqual(inbox.problem, .notARelay)
        XCTAssertEqual(inbox.nextLookAt, time.now.addingTimeInterval(300), "the spacing goes on: five minutes")
        relay.claimsFail = nil
        time.now = time.now.addingTimeInterval(3)
        let before = claims
        inbox.networkChanged(online: false)
        inbox.networkChanged(online: true)
        let asked = await eventually { self.claims == before + 1 && !inbox.isChecking }
        XCTAssertTrue(asked, "no gap opened by an answer that wasn't the relay's")
        XCTAssertNil(inbox.nextLookAt, "the relay's own answer: nothing armed")
    }
}
