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

    /// The names are the script's (`cartoon.py --install`): two of its six and two of its five, so nothing here depends on which.
    func testHITListsOwnSoundsAreTwoShotsAndTwoLoads() throws {
        let completing = [CompletionSound.shot, .whiz].map(\.displayName), adding = [AddSound.load, .pump].map(\.displayName)
        XCTAssertTrue(Set(completing).isSubset(of: ["Ricochet", "Double ricochet", "Bullseye", "Tin can", "Pop gun", "Ray gun"]) && Set(completing).count == 2, "\(completing)")
        XCTAssertTrue(Set(adding).isSubset(of: ["Load", "Load of 1.0.4", "Soft load", "Wooden load", "Double drop"]) && Set(adding).count == 2, "\(adding)")
        // No two choices in Settings go by one name.
        XCTAssertEqual(Set(CompletionSound.allCases.map(\.displayName)).count, CompletionSound.allCases.count)
        XCTAssertEqual(Set(AddSound.allCases.map(\.displayName)).count, AddSound.allCases.count)
        // And the files are two different ones each.
        XCTAssertNotEqual(try shots()[0].it.samples, try shots()[1].it.samples)
        XCTAssertNotEqual(try loads()[0].it.samples, try loads()[1].it.samples)
    }

    func testEverySoundOfOursIsShortCleanAndLeavesRoomForOthers() throws {
        let bubble = try Measured(CompletionSound.bubble.bundleURL, "bubble"), flip = try Measured(FlipSound.Choice.click.bundleURL, "flip")
        let safety = try Measured(FlipSound.Choice.safety.bundleURL, "safety")
        var all: [(name: String, it: Measured, length: ClosedRange<Double>)] = [("safety", safety, 60...120)]
        for (name, it) in try shots() { all.append((name, it, 200...650)) }
        for (name, it) in try loads() { all.append((name, it, 200...300)) }
        for (name, it, length) in all {
            XCTAssertTrue(length.contains(it.milliseconds), "\(name) lasts \(it.milliseconds) ms")
            XCTAssertLessThan(abs(it.samples.first ?? 1), 0.001, "\(name) begins in silence")
            XCTAssertLessThan(it.samples.suffix(40).map(abs).max() ?? 1, 0.002, "\(name) ends in silence")
            XCTAssertLessThan(it.peak, 0.5, "\(name) leaves room for others that still ring")
            XCTAssertLessThan(it.loudness, bubble.loudness, "\(name) is smaller than Bubble, which was the default once")
        }
        XCTAssertLessThan(safety.loudness, flip.loudness)
    }

    /// George on 1.0.4's load: "the clacks are in the wrong order; reversing them would sound more like loading a gun". Its two had their
    /// middle at 1,680 and 840 Hz.
    func testALoadGoesFromLowToHigh() throws {
        for (name, it) in try loads() where name != "Load of 1.0.4" {
            let first = try it.middle(in: 0..<100), second = try it.middle(in: 110..<it.milliseconds)
            XCTAssertGreaterThan(second, first * 1.25, "\(name): the second is the higher one: \(Int(first)) and \(Int(second)) Hz")
            XCTAssertLessThan(it.peak(in: 92..<108), 0.12, "\(name): quiet between the two")
        }
    }

    /// A ricochet whistles away: what is left of it at its end is lower than what it began with, and quieter.
    func testARicochetFallsAsItGoes() throws {
        for (name, it) in try shots() where name.localizedCaseInsensitiveContains("ricochet") {
            let early = try it.middle(in: 140..<220), late = try it.middle(in: 380..<500)
            XCTAssertGreaterThan(early, late * 1.2, "\(name): from \(Int(early)) to \(Int(late)) Hz")
            XCTAssertLessThan(it.peak(in: 400..<it.milliseconds), 0.4, name)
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
