#if os(macOS)
import XCTest
import AVFoundation
import Speech
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 237 (round 44): recordings through the very road the microphone takes: the converter, Apple's transcriber on this Mac, the
/// listener with its own times, the title, the parser. Only the microphone itself is missing (`RecordedFeed`).
///
/// They run where HITList has the transcriber's English model already. `TEST_RUNNER_HITLIST_SPEECH=1` fetches it first, as the first
/// press in the app does; GitHub's Macs skip them.
@MainActor
final class DeviceSpeechTests: XCTestCase {
    /// A recording in the microphone's place: the same pieces at the same pace, then silence for as long as it is listened to.
    final class RecordedFeed: SoundFeed, @unchecked Sendable {
        private let sound: AVAudioPCMBuffer
        private let pace: Double
        private let lock = NSLock()
        private var isStopped = false
        private var ended: (@Sendable () -> Void)?

        init(_ sound: AVAudioPCMBuffer, pace: Double = 1) {
            self.sound = sound
            self.pace = pace
        }

        func isAllowed() async -> Bool { true }

        func start(take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) async throws {
            lock.withLock { self.ended = ended }
            let sound = sound, pace = pace
            Task.detached {
                let piece = AVAudioFrameCount(sound.format.sampleRate / 10)
                var at: AVAudioFrameCount = 0
                while !self.lock.withLock({ self.isStopped }) {
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: sound.format, frameCapacity: piece) else { return }
                    buffer.frameLength = piece
                    let target = buffer.floatChannelData![0], source = sound.floatChannelData![0]
                    for frame in 0..<Int(piece) {
                        let place = Int(at) + frame
                        target[frame] = place < Int(sound.frameLength) ? source[place] : 0
                    }
                    at += piece
                    take(buffer)
                    try? await Task.sleep(for: .seconds(0.1 / pace))
                }
            }
        }

        func stop() {
            let ended = lock.withLock { () -> (@Sendable () -> Void)? in
                isStopped = true
                defer { self.ended = nil }
                return self.ended
            }
            ended?()
        }
    }

    private static let english = Locale(identifier: "en_US")

    /// A sentence said by the Mac's own voice.
    private func recording(_ words: String) async throws -> AVAudioPCMBuffer {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hitlist-said-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", file.path, words]
        try say.run()
        while say.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        let sound = try? AVAudioFile(forReading: file)
        let read = try XCTUnwrap(sound, "say wrote nothing (\(say.terminationStatus))")
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: read.processingFormat, frameCapacity: AVAudioFrameCount(read.length)))
        try read.read(into: buffer)
        XCTAssertGreaterThan(buffer.frameLength, 1000)
        return buffer
    }

    private var title = ""

    private func needModel(_ transcriber: Transcriber? = nil) async throws {
        let best = await Transcriber.best(for: Self.english)
        let modules = [try XCTUnwrap(transcriber ?? best).module]
        if ProcessInfo.processInfo.environment["HITLIST_SPEECH"] != nil {
            let request = try await AssetInventory.assetInstallationRequest(supporting: modules)
            print("MODEL \(await AssetInventory.status(forModules: modules)), \(request == nil ? "nothing to fetch" : "fetched")")
            try await request?.downloadAndInstall()
        }
        let status = await AssetInventory.status(forModules: modules)
        try XCTSkipUnless(status == .installed, "HITList has no English model on this Mac")
    }

    /// Listens to `words` as a card does, until the quiet after them ends it by itself. What the title held on the way, last first in time.
    private func hear(_ words: String, names: [String] = [], now: Date) async throws -> (shown: [String], result: QuickAddResult) {
        try await needModel()
        let sound = try await recording(words)
        title = ""
        var shown: [String] = []
        let text = Binding<String>(get: { self.title }, set: { self.title = $0; shown.append($0) })
        let parser = QuickAddParser(now: now, knownProjects: names, knownLabels: [])
        let listener = SpeechListener { DeviceSpeech(names: $0, feed: RecordedFeed(sound), language: Self.english) }
        let pressed = ContinuousClock.now
        var listens: Duration?, firstWord: Duration?
        listener.start(in: text, parser: parser)
        for _ in 0..<3_000 where listener.isOn {
            if listens == nil, listener.state == .listening { listens = .now - pressed }
            if firstWord == nil, !title.isEmpty { firstWord = .now - pressed }
            try await Task.sleep(for: .milliseconds(10))
        }
        print("TIMED listens \(listens ?? .zero), first word \(firstWord ?? .zero), off \(ContinuousClock.now - pressed), said in \(Double(sound.frameLength) / sound.format.sampleRate) s")
        XCTAssertEqual(listener.state, .off, "the quiet ended it")
        XCTAssertNil(listener.trouble)
        return (shown, QuickAddDraft(context: .inbox, text: title).result(parser))
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        // Wednesday 6 January 2027, ten in the morning, and days from it.
        Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 6 + day, hour: hour, minute: minute))!
    }

    func testBuyMilkTomorrowAtFour() async throws {
        let (shown, result) = try await hear("buy milk tomorrow at four p m", now: date(0, 10))
        XCTAssertEqual(result.title, "Buy milk")
        XCTAssertEqual(result.dueDate, date(1, 16))
        XCTAssertTrue(result.hasDueTime)
        XCTAssertGreaterThan(shown.count, 2, "the words came one after another: \(shown)")
        print("HEARD \(shown)")
    }

    func testCallTheBankNextMondayPriorityOne() async throws {
        let (shown, result) = try await hear("call the bank next monday priority one", now: date(0, 10))
        XCTAssertEqual(result.title, "Call the bank")
        XCTAssertEqual(result.dueDate, date(5))
        XCTAssertFalse(result.hasDueTime)
        XCTAssertEqual(result.priority, .p1)
        print("HEARD \(shown)")
    }

    func testAPauseInTheMiddle() async throws {
        let (shown, result) = try await hear("water the plants [[slnc 1500]] tomorrow at nine thirty a m", now: date(0, 10))
        XCTAssertEqual(result.title, "Water the plants", "one task, and no stop where the pause was")
        XCTAssertEqual(result.dueDate, date(1, 9, 30))
        XCTAssertTrue(result.hasDueTime)
        print("HEARD \(shown)")
    }

    /// Apple's other transcriber, for a language the first doesn't have, writes a time as "9.30 a.m.".
    func testTheOtherTranscribersTimesAreRead() async throws {
        try XCTSkipUnless(SpeechTranscriber.isAvailable, "not on this Mac")
        let transcriber = SpeechTranscriber(locale: Self.english, preset: .progressiveTranscription)
        try await needModel(.speech(transcriber))
        let sound = try await recording("meet the plumber tomorrow at nine thirty a m")
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let intake = SpeechIntake(format: try XCTUnwrap(format)) { _ in }
        let feed = RecordedFeed(sound, pace: 8)
        try await feed.start(take: intake.take, ended: intake.end)
        Task { try await Task.sleep(for: .seconds(1.5)); feed.stop() }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let heard = HeardBox()
        async let words: Void = Transcriber.speech(transcriber).read { heard.all.append($0) }
        if let last = try await analyzer.analyzeSequence(intake.inputs) { try await analyzer.finalizeAndFinish(through: last) }
        try await words
        let parser = QuickAddParser(now: date(0, 10))
        let title = try XCTUnwrap(SpeechListener.title(from: heard.all.last ?? "", parser: parser))
        print("HEARD \(heard.all.last ?? "-") | \(title)")
        XCTAssertEqual(parser.parse(title).dueDate, date(1, 9, 30), title)
    }

    private final class HeardBox: @unchecked Sendable { var all: [String] = [] }

    /// Stopped in the middle, as by a second press: what was said until then stays.
    func testAPressInTheMiddleKeepsWhatWasSaid() async throws {
        try await needModel()
        let sound = try await recording("buy milk and eggs and bread and butter and a lot of other things from the shop")
        title = ""
        let listener = SpeechListener { DeviceSpeech(names: $0, feed: RecordedFeed(sound), language: Self.english) }
        listener.start(in: Binding(get: { self.title }, set: { self.title = $0 }), parser: QuickAddParser())
        for _ in 0..<3_000 where !title.lowercased().contains("milk") { try await Task.sleep(for: .milliseconds(10)) }
        listener.stop()
        for _ in 0..<300 where listener.isOn { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(listener.state, .off)
        XCTAssertTrue(title.hasPrefix("Buy milk"), title)
        XCTAssertFalse(title.lowercased().contains("shop"), title)
    }

    /// A voice moves the bars and a quiet room does not.
    func testTheLevel() async throws {
        let sound = try await recording("buy milk")
        XCTAssertGreaterThan(SpeechIntake.level(of: sound), 0.4)
        let quiet = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: sound.format, frameCapacity: 1_000))
        quiet.frameLength = 1_000
        XCTAssertEqual(SpeechIntake.level(of: quiet), 0)
    }
}
#endif
