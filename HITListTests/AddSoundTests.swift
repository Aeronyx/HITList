import XCTest
import AVFoundation
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 44 (George: "Adding a task should have a small sound!"): what it is, that it is a small one, and that it plays
/// once when a person adds a task from quick add, never for a switch.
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

    func testDropUnlessChosenOtherwise() {
        XCTAssertEqual(AddSound.key, "delight.addSound")
        XCTAssertEqual(AddSound.allCases.map(\.displayName), ["Drop", "Tap", "None"])
        XCTAssertEqual(AddSound.selected(in: defaults), .drop)
        defaults.set("tap", forKey: AddSound.key)
        XCTAssertEqual(AddSound.selected(in: defaults), .tap)
        defaults.set("a sound of another version", forKey: AddSound.key)
        XCTAssertEqual(AddSound.selected(in: defaults), .drop)
        // The old switch of the completion's sound is not its switch.
        CompletionSound.select(.none, in: defaults)
        XCTAssertEqual(AddSound.selected(in: defaults), .drop)
    }

    /// In the bundle, short, and under the completion's: adding is the smaller moment of the two.
    func testBothAreSmallerThanTheCompletions() throws {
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
        XCTAssertEqual(asked, ["drop", "tap", nil])
    }

    #if os(macOS)
    /// The card itself in a window, its title given the keys: a task, one with sub-tasks, and a switch.
    func testQuickAddPlaysItOncePerAddAndNotForASwitch() throws {
        let container = ModelContainerFactory.preview()
        let popouts = PopoutController(draftDefaults: defaults)
        popouts.openQuickAdd(.inbox)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: QuickAddPopout(context: .inbox, onClose: {}).environment(popouts)
            .modelContainer(container).frame(width: 560, height: 400))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close(); withExtendedLifetime(container) {} }
        var found: HighlightNSTextView?
        for _ in 0..<100 where (found?.bounds.width ?? 0) == 0 {
            EventLoop.wait(0.05)
            found = window.contentView.flatMap(Self.title)
        }
        let title = try XCTUnwrap(found)
        window.makeFirstResponder(title)
        EventLoop.wait(0.3)

        /// Types a title and presses Return, in this process alone; the sounds it made and the tasks there are.
        func add(_ words: String) throws -> (sounds: Int, tasks: Int) {
            let before = CompletionFeedback.shared.adds
            title.selectAll(nil)
            title.insertText(words, replacementRange: title.selectedRange())
            EventLoop.wait(0.3)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                       context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            title.keyDown(with: event)
            EventLoop.wait(0.5)
            return (CompletionFeedback.shared.adds - before, try container.mainContext.fetchCount(FetchDescriptor<TaskItem>()))
        }
        let first = try add("Buy milk ")
        XCTAssertEqual(first.sounds, 1)
        XCTAssertEqual(first.tasks, 1)
        let second = try add("Pack for the trip tomorrow p1 ")
        XCTAssertEqual(second.sounds, 1)
        XCTAssertEqual(second.tasks, 2)
        let flipped = try add("Floss every day @Flipboard ")
        XCTAssertEqual(flipped.tasks, 3, "a switch was made")
        XCTAssertEqual(flipped.sounds, 0, "and is no task")
        let empty = try add("  ")
        XCTAssertEqual(empty.tasks, 3)
        XCTAssertEqual(empty.sounds, 0, "nothing added, nothing heard")
    }

    private static func title(in view: NSView) -> HighlightNSTextView? {
        (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap(Self.title).first
    }
    #endif
}
