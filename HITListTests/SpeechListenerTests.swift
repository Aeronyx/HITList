import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 237 (round 44): quick add's microphone, with a pretend one in its place. What is heard goes into the title, and what ends it.
@MainActor
final class SpeechListenerTests: XCTestCase {
    /// Says what the test tells it to.
    final class HandSpeech: SpeechSource, @unchecked Sendable {
        let events: AsyncThrowingStream<SpeechEvent, Error>
        let out: AsyncThrowingStream<SpeechEvent, Error>.Continuation
        private(set) var finishes = 0
        /// The last words, which come after the microphone is off.
        var last: String?
        init() { (events, out) = AsyncThrowingStream<SpeechEvent, Error>.makeStream() }
        func finish() {
            finishes += 1
            if finishes == 1, let last {
                out.yield(.words(last))
                out.finish()
            }
        }
    }

    private var title = ""
    private var binding: Binding<String> { Binding(get: { self.title }, set: { self.title = $0 }) }
    private let speech = HandSpeech()
    private var names: [String] = []
    private var now = Date()

    private func listener(quiet: Duration = .seconds(60), firstWord: Duration = .seconds(60), longest: Duration = .seconds(60),
                          lastWords: Duration = .seconds(60)) -> SpeechListener {
        let listener = SpeechListener { [unowned self] names in
            self.names = names
            return self.speech
        }
        listener.timing = .init(quiet: quiet, firstWord: firstWord, longest: longest, lastWords: lastWords)
        return listener
    }

    private var parser: QuickAddParser { QuickAddParser(now: now, knownProjects: ["Groceries"], knownLabels: ["errand"]) }

    private func until(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func begin(_ listener: SpeechListener) async {
        listener.start(in: binding, parser: parser)
        XCTAssertEqual(listener.state, .opening, "it answers the press at once")
        XCTAssertNil(listener.placeholder, "and does not say it listens before it does")
        speech.out.yield(.listening)
        await until("listens") { listener.state == .listening }
        XCTAssertEqual(listener.placeholder, "Listening…")
    }

    func testTheWordsAppearAsTheyAreSaid() async {
        let listener = listener()
        await begin(listener)
        XCTAssertEqual(names, ["Groceries", "errand"], "Groups and labels are its hints")
        for (heard, shown) in [("buy", "Buy"), ("Buy milk", "Buy milk"), ("Buy milk tomorrow at 4 p.m.", "Buy milk tomorrow at 4 pm"),
                               ("Task: buy milk tomorrow at 5.30 p.m.", "Buy milk tomorrow at 5:30 pm")] {
            speech.out.yield(.words(heard))
            await until(heard) { self.title == shown }
        }
        let result = QuickAddDraft(context: .inbox, text: title).result(parser)
        XCTAssertEqual(result.title, "Buy milk")
        XCTAssertTrue(result.hasDueTime)
        XCTAssertEqual(result.dueDate.map { Calendar.current.dateComponents([.hour, .minute], from: $0) }, DateComponents(hour: 17, minute: 30))
    }

    func testASecondPressStopsAndTheLastWordsStillCome() async {
        let listener = listener()
        await begin(listener)
        speech.out.yield(.words("Buy mil"))
        await until("the first words") { self.title == "Buy mil" }
        speech.last = "Buy milk tomorrow"
        listener.stop()
        XCTAssertEqual(speech.finishes, 1, "the microphone goes off")
        XCTAssertEqual(listener.state, .finishing)
        await until("off") { listener.state == .off }
        XCTAssertEqual(title, "Buy milk tomorrow")
        XCTAssertNil(listener.trouble)
    }

    /// Return, or the pill the moment after it was stopped: the task is added with its last words, not without them.
    func testWhatIsAskedForWhileWordsAreOnTheirWayWaitsForThem() async {
        let listener = listener(lastWords: .milliseconds(30))
        var added: [String] = []
        listener.whenDone { added.append("nothing was said") }
        XCTAssertEqual(added.count, 1, "at once when it doesn't listen")
        await begin(listener)
        speech.out.yield(.words("Buy milk tomorrow at"))
        await until("the words") { self.title == "Buy milk tomorrow at" }
        speech.last = "Buy milk tomorrow at 4 PM"
        listener.whenDone { added.append(self.title) }
        XCTAssertEqual(speech.finishes, 1, "it stops the microphone")
        XCTAssertEqual(added.count, 1)
        await until("added") { added.count == 2 }
        XCTAssertEqual(added.last, "Buy milk tomorrow at 4 PM")
        XCTAssertEqual(listener.state, .off)
    }

    func testLastWordsThatNeverComeAreNotWaitedFor() async {
        let listener = listener(lastWords: .milliseconds(30))
        await begin(listener)
        speech.out.yield(.words("Buy milk"))
        await until("the words") { self.title == "Buy milk" }
        var isDone = false
        listener.whenDone { isDone = true }
        await until("off") { listener.state == .off }
        XCTAssertEqual(title, "Buy milk")
        XCTAssertTrue(isDone)
    }

    func testTypingStopsItAndIsNeverWrittenOver() async {
        let listener = listener()
        await begin(listener)
        speech.out.yield(.words("Buy milk"))
        await until("the words") { self.title == "Buy milk" }
        // The letter is there before anything told the listener.
        title = "Buy milkshake"
        speech.out.yield(.words("Buy milk and eggs"))
        await until("off") { listener.state == .off }
        XCTAssertEqual(title, "Buy milkshake")
        XCTAssertGreaterThan(speech.finishes, 0)
    }

    func testTheCardSaysThatItsTitleChanged() async {
        let listener = listener()
        await begin(listener)
        speech.out.yield(.words("Buy milk"))
        await until("the words") { self.title == "Buy milk" }
        listener.titleChanged(to: title)
        XCTAssertTrue(listener.isOn, "its own words are no typing")
        title = "Buy"
        listener.titleChanged(to: title)
        XCTAssertEqual(listener.state, .off)
        XCTAssertGreaterThan(speech.finishes, 0)
    }

    /// The day and the Group picked on the chips before it listened stay.
    func testWhatTheChipsWroteStays() async {
        title = "#Groceries tomorrow "
        let listener = listener()
        await begin(listener)
        speech.out.yield(.words("buy"))
        await until("one word") { self.title == "#Groceries tomorrow Buy" }
        speech.out.yield(.words("buy milk"))
        await until("two") { self.title == "#Groceries tomorrow Buy milk" }
        let result = QuickAddDraft(context: .inbox, text: title).result(parser)
        XCTAssertEqual(result.title, "Buy milk")
        XCTAssertEqual(result.projectName, "Groceries")
    }

    func testQuietStopsIt() async {
        let listener = listener(quiet: .milliseconds(150))
        speech.last = "Buy milk"
        await begin(listener)
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(listener.state, .listening, "not before the first word: a person thinks first")
        for words in ["Buy", "Buy mi", "Buy mil"] {
            speech.out.yield(.words(words))
            try? await Task.sleep(for: .milliseconds(60))
        }
        XCTAssertEqual(speech.finishes, 0, "new words start the quiet again")
        await until("off") { listener.state == .off }
        XCTAssertEqual(speech.finishes, 1)
        XCTAssertEqual(title, "Buy milk")
        XCTAssertNil(listener.trouble)
    }

    func testNothingHeardIsSaidInOneLine() async {
        let listener = listener(firstWord: .milliseconds(50), lastWords: .milliseconds(30))
        await begin(listener)
        await until("off") { listener.state == .off }
        let other = SpeechListener { _ in EndsAtOnce() }
        other.timing.firstWord = .milliseconds(50)
        other.start(in: binding, parser: parser)
        await until("off") { other.state == .off }
        XCTAssertEqual(other.trouble, .nothingHeard)
        XCTAssertEqual(title, "")
        other.titleChanged(to: "b")
        XCTAssertNil(other.trouble, "gone with the first letter")
    }

    /// Listens, hears nothing, and ends when it is told to.
    private final class EndsAtOnce: SpeechSource {
        let events: AsyncThrowingStream<SpeechEvent, Error>
        private let out: AsyncThrowingStream<SpeechEvent, Error>.Continuation
        init() {
            (events, out) = AsyncThrowingStream<SpeechEvent, Error>.makeStream()
            out.yield(.listening)
        }
        func finish() { out.finish() }
    }

    func testAPersonWhoStopsItIsToldNothing() async {
        let listener = SpeechListener { _ in EndsAtOnce() }
        listener.start(in: binding, parser: parser)
        await until("listens") { listener.state == .listening }
        listener.stop()
        await until("off") { listener.state == .off }
        XCTAssertNil(listener.trouble)
    }

    func testItNeverListensForEver() async {
        let listener = listener(quiet: .milliseconds(200), longest: .milliseconds(300))
        speech.last = "On and on"
        await begin(listener)
        for step in 0..<40 where speech.finishes == 0 {
            speech.out.yield(.words("Word \(step)"))
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(speech.finishes, 1, "in the middle of a word")
        await until("off") { listener.state == .off }
    }

    func testARefusedMicrophoneIsOneLineWithTheWayToSettings() async {
        let listener = listener()
        listener.start(in: binding, parser: parser)
        speech.out.finish(throwing: SpeechTrouble.refused)
        await until("off") { listener.state == .off }
        XCTAssertEqual(listener.trouble?.notice.words, "HITList isn’t allowed to use the microphone.")
        XCTAssertNotNil(listener.trouble?.notice.settings)
        XCTAssertNil(SpeechTrouble.notReady.notice.settings, "nothing to change there")
    }

    func testTheLanguageIsFetchedOnce() async {
        let listener = listener()
        listener.start(in: binding, parser: parser)
        speech.out.yield(.preparing)
        await until("preparing") { listener.state == .preparing }
        XCTAssertEqual(listener.placeholder, "Getting speech ready…")
        speech.out.yield(.listening)
        await until("listens") { listener.state == .listening }
    }

    /// The card goes, or a chip opens while the microphone is still being asked for: off, and nothing comes later.
    func testCancelledBeforeItListens() async {
        let listener = listener()
        listener.start(in: binding, parser: parser)
        listener.stop()
        XCTAssertEqual(listener.state, .off)
        speech.out.yield(.listening)
        speech.out.yield(.words("Buy milk"))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(listener.state, .off)
        XCTAssertEqual(title, "")
        XCTAssertGreaterThan(speech.finishes, 0)
    }

    func testACardThatIsGoneLeavesNoMicrophoneOn() async {
        var listener: SpeechListener? = listener()
        await begin(listener!)
        listener = nil
        speech.out.yield(.level(0.5))
        await until("off") { self.speech.finishes > 0 }
    }

    /// The pill in every state (`QuickAddPill.role`).
    func testWhatThePillDoes() {
        typealias Pill = QuickAddPill
        XCTAssertEqual(Pill.role(canAdd: false, state: .off), .speak)
        XCTAssertEqual(Pill.role(canAdd: true, state: .off), .add, "from the first letter the arrow")
        for state in [SpeechListener.State.opening, .preparing, .listening] {
            for canAdd in [false, true] { XCTAssertEqual(Pill.role(canAdd: canAdd, state: state), .stop) }
        }
        XCTAssertEqual(Pill.role(canAdd: true, state: .finishing), .add, "the words that came can be added")
        XCTAssertEqual(Pill.role(canAdd: false, state: .finishing), .wait)
    }

    /// A test host hears nothing, whatever it presses: the microphone would ask whoever runs the tests.
    func testATestHostNeverOpensTheMicrophone() {
        XCTAssertTrue(SpeechListener.road([]) is SilentSpeech)
    }
}
