import XCTest
import AVFoundation
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 44 (George: "Adding a task should have a small sound!"): what it is, that it is a small one, and that it plays
/// once when a person adds a task or a switch from quick add.
@MainActor
final class AddSoundTests: XCTestCase {
    private final class Recorder: FeedbackOutput {
        var prepared = 0
        var played = 0
        func prepare() { prepared += 1 }
        func play() { played += 1 }
    }

    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "AddSoundTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testLoadUnlessChosenOtherwise() {
        XCTAssertEqual(AddSound.key, "delight.addSound")
        XCTAssertEqual(AddSound.allCases.map(\.rawValue), ["load", "pump", "drop", "tap", "none"], "what is stored on people's devices")
        XCTAssertEqual(AddSound.allCases.suffix(3).map(\.displayName), ["Drop", "Tap", "None"], "HITList's own two: `SoundSetTests`")
        XCTAssertEqual(AddSound.selected(in: defaults), .load)
        defaults.set("tap", forKey: AddSound.key)
        XCTAssertEqual(AddSound.selected(in: defaults), .tap)
        defaults.set("a sound of another version", forKey: AddSound.key)
        XCTAssertEqual(AddSound.selected(in: defaults), .load)
        // The old switch of the completion's sound is not its switch.
        CompletionSound.select(.none, in: defaults)
        XCTAssertEqual(AddSound.selected(in: defaults), .load)
    }

    /// In the bundle, short, and under the completion's: adding is the smaller moment of the two (`SoundSetTests` has HITList's own).
    func testBothClassicOnesAreSmallerThanTheCompletions() throws {
        /// Its length, and how loud it is: the energy of all of it, in dB (a click's peak says little).
        func measure(_ url: URL?) throws -> (seconds: Double, loudness: Double) {
            let file = try AVAudioFile(forReading: XCTUnwrap(url, "in the bundle"))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
            let rate = file.processingFormat.sampleRate
            let energy = samples.reduce(0.0) { $0 + Double($1 * $1) } / rate
            return (Double(file.length) / rate, 10 * log10(max(energy, 1e-18)))
        }
        let bubble = try measure(CompletionSound.bubble.bundleURL)
        for (sound, seconds) in [(AddSound.drop, 0.15), (.tap, 0.09)] {
            let it = try measure(sound.bundleURL)
            XCTAssertEqual(it.seconds, seconds, accuracy: 0.001)
            XCTAssertEqual(it.loudness, bubble.loudness - 7, accuracy: 0.5, "\(sound): 7 dB under the bubble")
        }
        XCTAssertNil(AddSound.none.bundleURL)
    }

    func testItPlaysAloneAndIsLoadedWithTheOthers() {
        let sound = Recorder(), haptics = Recorder(), adding = Recorder()
        let feedback = CompletionFeedback(defaults: defaults, sound: sound, haptics: haptics, addSound: adding)
        feedback.prepare()
        XCTAssertEqual([sound.prepared, haptics.prepared, adding.prepared], [1, 1, 1])
        feedback.taskAdded()
        XCTAssertEqual([sound.played, haptics.played, adding.played], [0, 0, 1], "no second haptic: the pill's tap was it")
        feedback.taskCompleted()
        XCTAssertEqual([sound.played, haptics.played, adding.played], [1, 1, 1])
        // The completion's switches are not its switches.
        CompletionSound.select(.none, in: defaults)
        defaults.set(false, forKey: CompletionFeedback.hapticsKey)
        feedback.taskAdded()
        XCTAssertEqual(adding.played, 2)
    }

    /// The real player: the choice is asked before every play, and None is silence.
    func testThePlayerFollowsTheChoice() {
        var asked: [String?] = []
        let defaults = defaults!
        let player = CompletionSoundPlayer {
            let url = AddSound.selected(in: defaults).bundleURL
            asked.append(url?.deletingPathExtension().lastPathComponent)
            return url
        }
        player.play()
        defaults.set("tap", forKey: AddSound.key)
        player.play()
        defaults.set("none", forKey: AddSound.key)
        player.play()
        XCTAssertEqual(asked, ["load", "tap", nil])
    }

    #if os(macOS)
    /// The card typed into, one task after another: each is heard once, a switch as well, and an empty title is not.
    func testQuickAddPlaysItOncePerAdd() throws {
        let card = try Card(.inbox, defaults: defaults)
        defer { card.close() }
        let first = try card.add("Buy milk ")
        XCTAssertEqual(first.sounds, 1)
        XCTAssertEqual(first.tasks, 1)
        let second = try card.add("Pack for the trip tomorrow p1 ")
        XCTAssertEqual(second.sounds, 1)
        XCTAssertEqual(second.tasks, 2)
        let flipped = try card.add("Floss every day @Flipboard ")
        XCTAssertEqual(flipped.tasks, 3, "a switch was made")
        XCTAssertEqual(flipped.sounds, 1, "and was typed into the same card, so it is answered the same way")
        let empty = try card.add("  ")
        XCTAssertEqual(empty.tasks, 3)
        XCTAssertEqual(empty.sounds, 0, "nothing added, nothing heard")
    }

    /// A task with a description and sub-tasks is saved in several steps, and heard once.
    func testATaskWithSubtasksIsHeardOnce() throws {
        var draft = QuickAddDraft(context: .inbox, text: "Pack for the trip")
        draft.notes = "For three days"
        draft.reveal(.description)
        draft.reveal(.subtasks)
        draft.subtaskLines = ["Socks", "Charger", ""]
        let card = try Card(.inbox, holding: draft, defaults: defaults)
        defer { card.close() }
        XCTAssertEqual(card.title.string, "Pack for the trip")
        XCTAssertEqual(try card.pressReturn(), 1)
        let task = try XCTUnwrap(card.container.mainContext.fetch(FetchDescriptor<TaskItem>()).first { $0.parent == nil })
        XCTAssertEqual(task.notes, "For three days")
        XCTAssertEqual(Set(task.orderedSubtasks.map(\.title)), ["Socks", "Charger"])
    }

    /// Into Shared Tasks, by a store in memory; and with Shared Tasks off, where the card says so and keeps the title.
    func testASharedTaskIsHeardOnceAndOnlyWhenItWasAdded() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        store.markFetched(.owned)
        store.markFetched(.joined)
        SharedTasksCenter.shared.useInTests(store)
        defer { SharedTasksCenter.shared.useInTests(nil) }
        let card = try Card(.sharedTasks, defaults: defaults)
        defer { card.close() }
        let shared = try card.add("Oat milk ")
        XCTAssertEqual(shared.sounds, 1)
        XCTAssertEqual(shared.tasks, 0, "none of your own")
        XCTAssertEqual(store.lists.flatMap(\.tasks).map(\.title.value), ["Oat milk"])

        SharedTasksCenter.shared.useInTests(nil)
        let refused = try card.add("Coffee beans ")
        XCTAssertEqual(refused.sounds, 0, "Shared Tasks is off: nothing added, nothing heard")
        XCTAssertEqual(store.lists.flatMap(\.tasks).count, 1)
        XCTAssertEqual(card.title.string, "Coffee beans ")
    }

    /// The card itself in a window, its title given the keys, in this process alone.
    @MainActor
    private final class Card {
        let container = ModelContainerFactory.preview()
        let title: HighlightNSTextView
        private let window: NSWindow
        /// They outlive the windows' views (`PopoutCloseTests`).
        private static var kept: [ModelContainer] = []

        /// `holding`: what the card had in it when the app was last alive (`QuickAddDraftStore`).
        init(_ context: QuickAddContext, holding draft: QuickAddDraft? = nil, defaults: UserDefaults) throws {
            Self.kept.append(container)
            let popouts = PopoutController(draftDefaults: defaults)
            popouts.openQuickAdd(context)
            if let draft { QuickAddDraftStore.save(draft, card: try XCTUnwrap(popouts.state.quickAdd?.id), to: defaults) }
            window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: QuickAddPopout(context: context, onClose: {}).environment(popouts)
                .modelContainer(container).frame(width: 560, height: 400))
            window.makeKeyAndOrderFront(nil)
            var found: HighlightNSTextView?
            for _ in 0..<100 where (found?.bounds.width ?? 0) == 0 {
                EventLoop.wait(0.05)
                found = window.contentView.flatMap(Self.title)
            }
            title = try XCTUnwrap(found)
            window.makeFirstResponder(title)
            EventLoop.wait(0.3)
        }

        func close() {
            window.contentView = nil
            window.orderOut(nil)
            window.close()
        }

        /// Types a title and presses Return; the sounds it made and the tasks there are.
        func add(_ words: String) throws -> (sounds: Int, tasks: Int) {
            title.selectAll(nil)
            title.insertText(words, replacementRange: title.selectedRange())
            EventLoop.wait(0.3)
            let sounds = try pressReturn()
            return (sounds, try container.mainContext.fetchCount(FetchDescriptor<TaskItem>()))
        }

        /// Return in the title; how many sounds it made.
        func pressReturn() throws -> Int {
            let before = CompletionFeedback.shared.adds
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                       context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            title.keyDown(with: event)
            EventLoop.wait(0.5)
            return CompletionFeedback.shared.adds - before
        }

        private static func title(in view: NSView) -> HighlightNSTextView? {
            (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap(title).first
        }
    }
    #endif
}
