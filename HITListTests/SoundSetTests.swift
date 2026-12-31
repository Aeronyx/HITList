import XCTest
import Accelerate
import AVFoundation
@testable import HITList

/// Brief 245 (George: "Make the 'Add task' noise a non-realistic gun-loading … the complete task noise a gunshot/bullet whiz
/// … Keep the current sound effects as an alternative"): the two sets, who gets the new sounds, and the files themselves,
/// measured as `dev/sounds/measure.py` measures them.
@MainActor
final class SoundSetTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "SoundSetTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private var heard: [String] { [CompletionSound.selected(in: defaults).rawValue, AddSound.selected(in: defaults).rawValue] }

    // MARK: The sets

    func testEachSetIsItsTwoSounds() {
        XCTAssertEqual(SoundSet.allCases.map(\.displayName), ["HITList", "Classic"])
        XCTAssertEqual([SoundSet.hitlist.completing, SoundSet.classic.completing], [.shot, .bubble])
        XCTAssertEqual([SoundSet.hitlist.adding, SoundSet.classic.adding], [.load, .drop])
        XCTAssertEqual([CompletionSound.fallback, SoundSet.hitlist.completing], [.shot, .shot], "HITList's own are the default")
        XCTAssertEqual([AddSound.fallback, SoundSet.hitlist.adding], [.load, .load])
        for set in SoundSet.allCases { XCTAssertEqual(SoundSet.of(completing: set.completing, adding: set.adding), set) }
    }

    func testWhichSetIsOnFollowsFromTheTwoSounds() {
        XCTAssertEqual(SoundSet.of(completing: .whiz, adding: .load), .hitlist, "the other shot is of the same set")
        XCTAssertEqual(SoundSet.of(completing: .swish, adding: .tap), .classic)
        XCTAssertNil(SoundSet.of(completing: .shot, adding: .drop), "a mix is neither")
        XCTAssertNil(SoundSet.of(completing: .bubble, adding: .pump))
        XCTAssertEqual(SoundSet.of(completing: .none, adding: .load), .hitlist, "what is off doesn't decide")
        XCTAssertEqual(SoundSet.of(completing: .custom, adding: .drop), .classic, "nor does somebody's own")
        XCTAssertNil(SoundSet.of(completing: .none, adding: .none))
        XCTAssertNil(SoundSet.of(completing: .custom, adding: .none))
    }

    // MARK: Who gets the new ones

    /// George: whoever had the old defaults gets the new sounds, once; whoever chose another, their own or none keeps it.
    func testTheOldDefaultsBecomeTheNewOnesOnceAndAChoiceStays() {
        /// What 1.0.3 had stored (nil: nothing), and what is heard after the step.
        let before: [(completing: String?, on: Bool?, adding: String?, after: [String], name: String)] = [
            (nil, nil, nil, ["shot", "load"], "never touched"),
            ("bubble", true, "drop", ["shot", "load"], "tried others and came back"),
            ("swish", true, nil, ["swish", "load"], "another sound for completing"),
            (nil, nil, "tap", ["shot", "tap"], "another sound for adding"),
            ("custom", true, "drop", ["custom", "load"], "a file of their own"),
            ("none", false, "none", ["none", "none"], "both off"),
            (nil, false, nil, ["none", "load"], "off with the switch of old"),
            ("pop", true, nil, ["shot", "load"], "a sound that is long gone, so the default was heard"),
        ]
        for state in before {
            defaults.removePersistentDomain(forName: suite)
            if let name = state.completing { defaults.set(name, forKey: CompletionSound.key) }
            if let on = state.on { defaults.set(on, forKey: CompletionFeedback.soundKey) }
            if let name = state.adding { defaults.set(name, forKey: AddSound.key) }
            SoundSet.adoptOnce(in: defaults)
            XCTAssertEqual(heard, state.after, state.name)
            // Classic chosen after that is a choice, and the next starts leave it.
            CompletionSound.select(.bubble, in: defaults)
            defaults.set(AddSound.drop.rawValue, forKey: AddSound.key)
            SoundSet.adoptOnce(in: defaults)
            XCTAssertEqual(heard, ["bubble", "drop"], "\(state.name): only once")
        }
    }

    // MARK: The Flipboard

    /// George: the Flipboard stays exactly as it is. Neither set changes how it sounds; another click is there for who picks it.
    func testTheFlipboardSoundsAsItDid() {
        for set in SoundSet.allCases {
            CompletionSound.select(set.completing, in: defaults)
            defaults.set(set.adding.rawValue, forKey: AddSound.key)
            XCTAssertEqual(FlipSound.Choice.selected(in: defaults), .click, "\(set)")
        }
        XCTAssertEqual(FlipSound.Choice.click.bundleURL?.lastPathComponent, "flip.caf")
        XCTAssertEqual(FlipSound.charged.bundleURL?.lastPathComponent, "bubble.caf", "a charger that fills up")
        defaults.set("safety", forKey: FlipSound.Choice.key)
        XCTAssertEqual(FlipSound.Choice.selected(in: defaults), .safety)
        XCTAssertEqual(FlipSound.Choice.allCases.map(\.displayName), ["Click", "Safety catch"])
    }

    // MARK: The files

    /// A sound's samples and what matters of them.
    private struct Measured {
        let samples: [Float]
        let rate: Double

        init(_ url: URL?, _ name: String) throws {
            let file = try AVAudioFile(forReading: XCTUnwrap(url, "\(name) is in the bundle"))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            XCTAssertEqual(file.fileFormat.channelCount, 1, name)
            XCTAssertEqual(file.fileFormat.sampleRate, 44_100, name)
            samples = Array(UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
            rate = file.processingFormat.sampleRate
        }

        var milliseconds: Double { Double(samples.count) / rate * 1000 }
        var peak: Double { Double(samples.map(abs).max() ?? 0) }
        /// The energy of all of it, in dB.
        var loudness: Double { 10 * log10(max(samples.reduce(0.0) { $0 + Double($1 * $1) } / rate, 1e-18)) }

        /// The energy at each frequency, `width` Hz apart.
        private var spectrum: (energy: [Float], width: Double) {
            get throws {
                let count = 32_768
                let whole = samples + [Float](repeating: 0, count: count - samples.count)
                let made = try vDSP.DiscreteFourierTransform(count: count, direction: .forward, transformType: .complexComplex, ofType: Float.self)
                    .transform(real: whole, imaginary: [Float](repeating: 0, count: count))
                return (zip(made.real, made.imaginary).prefix(count / 2).map { $0 * $0 + $1 * $1 }, rate / Double(count))
            }
        }

        /// The share of its energy between two frequencies.
        func share(from low: Double, to high: Double) throws -> Double {
            let (energy, width) = try spectrum
            let part = energy[Int(low / width)..<Int(high / width)].reduce(0, +)
            return Double(part / energy.reduce(0, +))
        }

        /// How loud `milliseconds` of it are from a moment on, as a share of its peak.
        func rest(after milliseconds: Double) -> Double {
            Double(samples.dropFirst(Int(milliseconds / 1000 * rate)).map(abs).max() ?? 0) / peak
        }
    }

    func testTheNewSoundsAreWhatTheBriefAskedFor() throws {
        let shot = try Measured(CompletionSound.shot.bundleURL, "shot"), whiz = try Measured(CompletionSound.whiz.bundleURL, "whiz")
        let load = try Measured(AddSound.load.bundleURL, "load"), pump = try Measured(AddSound.pump.bundleURL, "pump")
        let safety = try Measured(FlipSound.Choice.safety.bundleURL, "safety"), flip = try Measured(FlipSound.Choice.click.bundleURL, "flip")
        for (name, it, length) in [("shot", shot, 350.0...500), ("whiz", whiz, 350...500), ("load", load, 220...300), ("pump", pump, 220...300), ("safety", safety, 60...120)] {
            XCTAssertTrue(length.contains(it.milliseconds), "\(name) lasts \(it.milliseconds) ms")
            XCTAssertLessThan(abs(it.samples.first ?? 1), 0.001, "\(name) begins in silence")
            XCTAssertLessThan(it.samples.suffix(40).map(abs).max() ?? 1, 0.002, "\(name) ends in silence")
            XCTAssertLessThan(it.peak, 0.5, "\(name) leaves room for others that still ring")
            XCTAssertLessThan(try it.share(from: 3000, to: 6000), 0.05, "\(name): little where a small speaker turns harsh")
            XCTAssertLessThan(try it.share(from: 0, to: 300), 0.08, "\(name): nothing that a phone's speaker would lose")
        }
        // Neither is louder than the sound it stands in for, and adding stays the smaller of the two moments.
        let bubble = try Measured(CompletionSound.bubble.bundleURL, "bubble"), drop = try Measured(AddSound.drop.bundleURL, "drop")
        for it in [shot, whiz] { XCTAssertLessThan(it.loudness, bubble.loudness - 3) }
        for it in [load, pump] { XCTAssertLessThan(it.loudness, drop.loudness - 3) }
        for add in [load, pump] { for done in [shot, whiz] { XCTAssertEqual(add.loudness, done.loudness - 6, accuracy: 2.5) } }
        XCTAssertLessThan(safety.loudness, flip.loudness)
        // "chk-chk": two strokes with quiet between them, and no tail.
        for it in [load, pump] {
            let between = it.samples[Int(0.085 * it.rate)..<Int(0.115 * it.rate)].map(abs).max() ?? 1
            XCTAssertLessThan(Double(between), it.peak * 0.02, "quiet between the two")
            XCTAssertLessThan(it.rest(after: 230), 0.05, "no tail")
        }
        for it in [shot, whiz] { XCTAssertLessThan(it.rest(after: 300), 0.08, "gone quickly") }
    }

    /// Ten adds in a row, quicker than anybody types, and a completion while the last one still rings: the three players take
    /// turns without cutting one another off, and all of it together stays far from the ceiling.
    func testTenAddsInARowAndACompletionWhileTheLastStillRings() throws {
        let load = try Measured(AddSound.load.bundleURL, "load"), shot = try Measured(CompletionSound.shot.bundleURL, "shot")
        let apart = 0.12, players = 3
        XCTAssertLessThan(load.milliseconds / 1000, apart * Double(players), "a player is free again before its turn comes again")
        var together = [Float](repeating: 0, count: Int(2 * load.rate))
        for add in 0..<10 {
            let start = Int(Double(add) * apart * load.rate)
            for (i, sample) in load.samples.enumerated() { together[start + i] += sample }
        }
        let last = Int((9 * apart + 0.06) * load.rate)
        for (i, sample) in shot.samples.enumerated() { together[last + i] += sample }
        XCTAssertLessThan(together.map(abs).max() ?? 1, 0.5, "never near the ceiling, where it would crackle")

        // And the real players, unheard in a test's app: every one of the eleven starts.
        let adding = CompletionSoundPlayer { AddSound.load.bundleURL }, completing = CompletionSoundPlayer { CompletionSound.shot.bundleURL }
        for _ in 0..<10 { XCTAssertTrue(adding.start()) }
        XCTAssertTrue(completing.start())
        XCTAssertFalse(CompletionSoundPlayer { nil }.start(), "none is silence")
    }

    /// Every sound file in the app belongs to a choice, and every choice has its file. The one besides them is the badge's silence.
    func testNoFileWithoutAChoice() throws {
        let chosen = CompletionSound.allCases.compactMap(\.bundleURL) + AddSound.allCases.compactMap(\.bundleURL) + FlipSound.Choice.allCases.compactMap(\.bundleURL)
        XCTAssertEqual(chosen.count, CompletionSound.builtIns.count + AddSound.allCases.count - 1 + FlipSound.Choice.allCases.count)
        let bundled = try XCTUnwrap(Bundle.main.urls(forResourcesWithExtension: "caf", subdirectory: nil))
        XCTAssertEqual(Set(bundled.map(\.lastPathComponent)), Set(chosen.map(\.lastPathComponent)).union([NotificationScheduler.silence]))
    }
}
