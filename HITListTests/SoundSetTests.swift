import XCTest
import Accelerate
import AVFoundation
@testable import HITList

/// Brief 245 (George: "various sound effects match the brand. Keep the current sound effects as an alternative"): the two sets and
/// who gets the new sounds. Brief 250: the files themselves, cut from recordings of real guns since 1.0.5 (`dev/sounds/guns.py`).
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
        XCTAssertEqual(SoundSet.of(completing: .whiz, adding: .pump), .hitlist, "the other shot and the other load are of the same set")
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

        /// What is heard of it between two moments, in milliseconds.
        func part(_ span: Range<Double>) -> ArraySlice<Float> {
            samples[min(Int(span.lowerBound / 1000 * rate), samples.count)..<min(Int(span.upperBound / 1000 * rate), samples.count)]
        }

        /// The loudest moment of a part, as a share of the loudest of all.
        func peak(in span: Range<Double>) -> Double { Double(part(span).map(abs).max() ?? 0) / peak }

        /// The share of all its energy that a part has.
        func energy(in span: Range<Double>) -> Double {
            Double(part(span).reduce(0) { $0 + $1 * $1 } / samples.reduce(0) { $0 + $1 * $1 })
        }

        /// The energy at each frequency of a part, `width` Hz apart.
        private func spectrum(_ span: Range<Double>) throws -> (energy: [Float], width: Double) {
            let count = 32_768, heard = part(span)
            let whole = Array(heard) + [Float](repeating: 0, count: count - heard.count)
            let made = try vDSP.DiscreteFourierTransform(count: count, direction: .forward, transformType: .complexComplex, ofType: Float.self)
                .transform(real: whole, imaginary: [Float](repeating: 0, count: count))
            return (zip(made.real, made.imaginary).prefix(count / 2).map { $0 * $0 + $1 * $1 }, rate / Double(count))
        }

        /// The share of its energy between two frequencies.
        func share(_ band: ClosedRange<Double>) throws -> Double {
            let (energy, width) = try spectrum(0..<milliseconds)
            return Double(energy[Int(band.lowerBound / width)..<Int(band.upperBound / width)].reduce(0, +) / energy.reduce(0, +))
        }

        /// How high a part sounds: the middle of its energy, in octaves, as a frequency.
        func middle(in span: Range<Double>) throws -> Double {
            let (energy, width) = try spectrum(span)
            let octaves = energy.indices.dropFirst().reduce(0.0) { $0 + Double(energy[$1]) * log2(Double($1) * width) }
            return pow(2, octaves / Double(energy.dropFirst().reduce(0, +)))
        }
    }

    private func shots() throws -> [(name: String, it: Measured)] {
        try [CompletionSound.shot, .whiz].map { ($0.displayName, try Measured($0.bundleURL, $0.displayName)) }
    }

    private func loads() throws -> [(name: String, it: Measured)] {
        try [AddSound.load, .pump].map { ($0.displayName, try Measured($0.bundleURL, $0.displayName)) }
    }

    /// The names are the script's (`guns.py --install`): two of its four each time, so nothing here depends on which.
    func testTheGunsSoundsAreTwoShotsAndTwoLoadsOfFour() throws {
        let completing = [CompletionSound.shot, .whiz].map(\.displayName), adding = [AddSound.load, .pump].map(\.displayName)
        XCTAssertTrue(Set(completing).isSubset(of: ["Pistol", "Silenced", "Magnum", "Shell"]) && Set(completing).count == 2, "\(completing)")
        XCTAssertTrue(Set(adding).isSubset(of: ["Slide", "Pump", "Magazine", "Hammer"]) && Set(adding).count == 2, "\(adding)")
        // And the files are two different ones each.
        XCTAssertNotEqual(try shots()[0].it.samples, try shots()[1].it.samples)
        XCTAssertNotEqual(try loads()[0].it.samples, try loads()[1].it.samples)
    }

    func testEveryGunSoundIsShortCleanAndLeavesRoomForOthers() throws {
        let bubble = try Measured(CompletionSound.bubble.bundleURL, "bubble"), flip = try Measured(FlipSound.Choice.click.bundleURL, "flip")
        let safety = try Measured(FlipSound.Choice.safety.bundleURL, "safety")
        var all: [(name: String, it: Measured, length: ClosedRange<Double>)] = [("safety", safety, 60...120)]
        for (name, it) in try shots() { all.append((name, it, 300...450)) }
        for (name, it) in try loads() { all.append((name, it, 200...300)) }
        for (name, it, length) in all {
            XCTAssertTrue(length.contains(it.milliseconds), "\(name) lasts \(it.milliseconds) ms")
            XCTAssertLessThan(abs(it.samples.first ?? 1), 0.001, "\(name) begins in silence")
            XCTAssertLessThan(it.samples.suffix(40).map(abs).max() ?? 1, 0.002, "\(name) ends in silence")
            XCTAssertLessThan(it.peak, 0.5, "\(name) leaves room for others that still ring")
        }
        // Small beside what they stand in for, and the catch beside the Flipboard's click.
        for (name, it, _) in all { XCTAssertLessThan(it.loudness, bubble.loudness - 10, name) }
        XCTAssertLessThan(safety.loudness, flip.loudness)
    }

    /// George on 1.0.4's shot: "doesn't sound good or like a satisfying gun firing sound … too loud". It was a tone that fell for a third
    /// of a second. A shot is a crack that is over at once, with weight a phone's speaker can show and a bite, and behind it one small thing.
    func testAShotIsACrackAndOneSmallThingAfterIt() throws {
        for (name, it) in try shots() {
            XCTAssertGreaterThan(it.energy(in: 0..<60), 0.9, "\(name): over at once (1.0.4's had 0.74)")
            XCTAssertLessThan(it.energy(in: 0..<1), 0.01, "\(name): and yet no click of the file's own")
            XCTAssertGreaterThan(it.peak(in: 0..<20), 0.999, "\(name): the loudest moment is the first")
            XCTAssertTrue((0.05...0.4).contains(it.peak(in: 75..<300)), "\(name): the slide or the case, quiet: \(it.peak(in: 75..<300))")
            XCTAssertGreaterThan(try it.share(250...600), 0.1, "\(name): weight where a phone's speaker has any")
            XCTAssertGreaterThan(try it.share(2000...8000), 0.18, "\(name): and a bite")
        }
    }

    /// George on 1.0.4's load: "underwater, a bit too quiet, and the clacks are in the wrong order; reversing them would sound more
    /// like loading a gun". Its two had their middle at 1,680 and 840 Hz, and a tenth of its energy between 2 and 8 kHz.
    func testALoadIsADeepClackAndThenABrightOne() throws {
        for (name, it) in try loads() {
            let deep = try it.middle(in: 0..<80), bright = try it.middle(in: 80..<it.milliseconds)
            XCTAssertGreaterThan(bright, deep * 2, "\(name): the second an octave over the first, or more: \(Int(deep)) and \(Int(bright)) Hz")
            XCTAssertTrue((0.3...0.8).contains(it.peak(in: 0..<60)), "\(name): one clack")
            XCTAssertLessThan(it.peak(in: 65..<95), 0.05, "\(name): quiet between the two")
            XCTAssertGreaterThan(it.peak(in: 95..<180), 0.999, "\(name): and the one that lands")
            XCTAssertLessThan(it.peak(in: 220..<it.milliseconds), 0.02, "\(name): no tail")
            XCTAssertGreaterThan(try it.share(2000...8000), 0.5, "\(name): metal, not under water")
        }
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
