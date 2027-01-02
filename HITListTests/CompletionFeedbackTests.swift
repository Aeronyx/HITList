import XCTest
@testable import HITList

@MainActor
final class CompletionFeedbackTests: XCTestCase {
    private final class Recorder: FeedbackOutput {
        var prepared = 0
        var played = 0
        func prepare() { prepared += 1 }
        func play() { played += 1 }
    }

    private var suites: [String] = []

    private func makeDefaults() -> UserDefaults {
        let name = "HITListTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
        suites = []
    }

    func testDoesNothingWhenBothTogglesAreOff() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: CompletionFeedback.soundKey)
        defaults.set(false, forKey: CompletionFeedback.hapticsKey)
        let sound = Recorder(), haptics = Recorder()
        let feedback = CompletionFeedback(defaults: defaults, sound: sound, haptics: haptics)

        feedback.prepare()
        feedback.taskCompleted()
        feedback.taskCompleted()

        XCTAssertEqual(sound.prepared + sound.played, 0)
        XCTAssertEqual(haptics.prepared + haptics.played, 0)
    }

    func testBothTogglesDefaultOn() {
        let sound = Recorder(), haptics = Recorder()
        let feedback = CompletionFeedback(defaults: makeDefaults(), sound: sound, haptics: haptics)

        feedback.prepare()
        feedback.taskCompleted()

        XCTAssertEqual(sound.prepared, 1)
        XCTAssertEqual(sound.played, 1)
        XCTAssertEqual(haptics.prepared, 1)
        XCTAssertEqual(haptics.played, 1)
    }

    func testEachToggleGatesOnlyItsOwnOutput() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: CompletionFeedback.soundKey)
        let sound = Recorder(), haptics = Recorder()
        let feedback = CompletionFeedback(defaults: defaults, sound: sound, haptics: haptics)

        feedback.taskCompleted()
        XCTAssertEqual(sound.played, 0)
        XCTAssertEqual(haptics.played, 1)

        // Flipping the toggle takes effect on the next completion, no relaunch.
        defaults.set(true, forKey: CompletionFeedback.soundKey)
        defaults.set(false, forKey: CompletionFeedback.hapticsKey)
        feedback.taskCompleted()
        XCTAssertEqual(sound.played, 1)
        XCTAssertEqual(haptics.played, 1)
    }

    // MARK: The sound's own queue (round 46)

    /// Headphones that have gone to sleep: whoever starts a sound waits until they have woken (`wake`).
    private final class Headphones: @unchecked Sendable {
        final class Voice: SoundVoice {
            let phones: Headphones
            init(_ phones: Headphones) { self.phones = phones }
            func makeReady() {}
            func start() -> Bool { phones.start() }
        }

        private let lock = NSCondition()
        private var isAwake = false
        private(set) var asked = 0
        private(set) var started = 0
        private(set) var onTheMainThread = false

        func wake() { lock.withLock { isAwake = true; lock.broadcast() } }

        func start() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if Thread.isMainThread { onTheMainThread = true }
            asked += 1
            lock.broadcast()
            // No longer than half a minute: a test that fails is to end.
            while !isAwake, lock.wait(until: Date().addingTimeInterval(30)) {}
            started += 1
            lock.broadcast()
            return true
        }

        /// Waits until as many sounds as this were asked for, or have begun.
        func wait(asked: Int = 0, started: Int = 0) {
            lock.lock()
            defer { lock.unlock() }
            while self.asked < asked || self.started < started, lock.wait(until: Date().addingTimeInterval(30)) {}
        }
    }

    private func soundFile() throws -> URL { try XCTUnwrap(CompletionSound.shot.bundleURL) }

    /// A tap does not wait for its sound: it is over while the headphones still sleep, and nothing of it ran on the main thread.
    func testASoundThatHangsHoldsNoTap() throws {
        let phones = Headphones(), url = try soundFile()
        let player = CompletionSoundPlayer(voice: { _ in Headphones.Voice(phones) }, waits: SoundWait()) { url }
        let feedback = CompletionFeedback(defaults: makeDefaults(), sound: player, haptics: Recorder(), addSound: player)
        feedback.taskCompleted()
        phones.wait(asked: 1)
        XCTAssertEqual(phones.started, 0, "the tap is over, and its sound has not begun")
        feedback.taskAdded()
        XCTAssertEqual(phones.started, 0)
        phones.wake()
        phones.wait(started: 1)
        XCTAssertFalse(phones.onTheMainThread)
    }

    /// Tasks checked while the headphones wake are not as many shots at once: a sound that has waited too long is left out.
    func testASoundThatComesTooLateIsLeftOut() throws {
        final class Clock: @unchecked Sendable { var now: TimeInterval = 0 }
        let phones = Headphones(), url = try soundFile(), clock = Clock(), waits = SoundWait()
        let player = CompletionSoundPlayer(voice: { _ in Headphones.Voice(phones) }, clock: { clock.now }, waits: waits) { url }
        player.play()
        phones.wait(asked: 1)
        for _ in 0..<4 { player.play() }
        clock.now = CompletionSoundPlayer.latest + 1
        phones.wake()
        phones.wait(started: 1)
        // Behind everything that was asked for until now.
        XCTAssertTrue(player.start())
        XCTAssertEqual(phones.asked, 2, "the first, and the one just asked for")
        XCTAssertEqual(waits.since(0), CompletionSoundPlayer.latest + 1, "and the log hears how long the first one took")
    }

    /// The haptic belongs to the finger: it comes before the sound is asked for.
    func testTheHapticComesFirst() {
        final class Order: FeedbackOutput {
            let name: String
            let heard: (String) -> Void
            init(_ name: String, _ heard: @escaping (String) -> Void) { (self.name, self.heard) = (name, heard) }
            func prepare() {}
            func play() { heard(name) }
        }
        var order: [String] = []
        let hear: (String) -> Void = { order.append($0) }
        CompletionFeedback(defaults: makeDefaults(), sound: Order("sound", hear), haptics: Order("haptic", hear)).taskCompleted()
        XCTAssertEqual(order, ["haptic", "sound"])
    }
}
