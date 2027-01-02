import Foundation
import AVFoundation
import OSLog
import QuartzCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// One channel of completion feedback (the sound, or the haptic).
@MainActor
protocol FeedbackOutput: AnyObject {
    /// Loads whatever the first `play()` would otherwise wait for. Cheap after the first call.
    func prepare()
    func play()
}

/// The sound and haptic that confirm a completed task, and the sound of an added one (round 44). Settings
/// (`DelightSettingsSection`) picks the sounds (`CompletionSound`, default `shot`; `AddSound`, default `load`; `SoundSet` for both) and
/// toggles the haptic (default on).
@MainActor
final class CompletionFeedback {
    nonisolated static let soundKey = "delight.sound"
    nonisolated static let hapticsKey = "delight.haptics"

    static let shared = CompletionFeedback()

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "delight")

    private let defaults: UserDefaults
    private let sound: FeedbackOutput
    private let haptics: FeedbackOutput
    private let addSound: FeedbackOutput
    private var waiting: Task<Void, Never>?
    /// How often a task's adding was heard in this run (the tests count them).
    private(set) var adds = 0

    /// Nil outputs mean the real sound and haptic (default arguments can't build main-actor objects).
    init(defaults: UserDefaults = AppGroup.defaults, sound: FeedbackOutput? = nil, haptics: FeedbackOutput? = nil,
         addSound: FeedbackOutput? = nil) {
        self.defaults = defaults
        self.sound = sound ?? CompletionSoundPlayer { CompletionSound.resolvedURL(in: defaults, custom: CustomSoundStore(defaults: defaults)) }
        self.haptics = haptics ?? CompletionHaptic()
        self.addSound = addSound ?? CompletionSoundPlayer { AddSound.selected(in: defaults).bundleURL }
    }

    /// Off when the sound is `none`. `soundKey` is the original on/off toggle, kept in step by
    /// `CompletionSound.select`.
    var isSoundEnabled: Bool {
        (defaults.object(forKey: Self.soundKey) as? Bool ?? true) && CompletionSound.selected(in: defaults) != .none
    }
    var areHapticsEnabled: Bool { defaults.object(forKey: Self.hapticsKey) as? Bool ?? true }

    /// Call when a task list appears so the first completion, and the first task added, play without a loading hitch.
    func prepare() {
        if isSoundEnabled { sound.prepare() }
        if areHapticsEnabled { haptics.prepare() }
        addSound.prepare()
    }

    /// `prepare()` once the page that has just come up is drawn and at rest: loading the sound held the first page's first frame
    /// (round 43). A completion before then loads it itself.
    func prepareSoon() {
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.afterThePage)
            self?.waiting = nil
            self?.prepare()
        }
    }

    /// Longer than a page takes to come up (`HITMotion.TabSwitch`), shorter than a person takes to complete something on it.
    static let afterThePage = Duration.milliseconds(500)

    /// The ▶ button in Settings: plays the selected sound even while it isn't otherwise played.
    func previewSound() {
        sound.play()
    }

    /// As the tap is answered, before the task is saved: the haptic belongs to the finger, and the sound waits for nobody.
    func taskCompleted() {
        let playSound = isSoundEnabled, playHaptic = areHapticsEnabled
        if playHaptic { haptics.play() }
        if playSound { sound.play() }
        Self.log.debug("Completion feedback: sound \(playSound), haptic \(playHaptic)")
    }

    /// A person added a task in quick add (`QuickAddPopout.save`): the sound alone, once, however many were added. The
    /// iPhone's haptic is the tap of the card's pill, and stays the only one.
    func taskAdded() {
        adds += 1
        addSound.play()
    }
}

/// One sound, loaded and ready: the system's player, or a test's that hangs as a pair of headphones does.
protocol SoundVoice: AnyObject {
    func makeReady()
    /// From its beginning. False: it didn't start.
    func start() -> Bool
}

extension AVAudioPlayer: SoundVoice {
    func makeReady() { _ = prepareToPlay() }

    func start() -> Bool {
        currentTime = 0
        return play()
    }
}

/// Plays the sound chosen (`CompletionSound`, `AddSound`), loading it on first use and again whenever the choice (or
/// the custom file) changes. Played in the ambient audio category, so the ring/silent switch mutes it
/// and it mixes with music instead of pausing it.
///
/// **Nothing of it happens on the main thread** (round 46). To load the first sound takes a Mac 125 ms, to start one 60, and after a few quiet
/// seconds 30 to 50 again, as the system wakes its output; on an iPhone the first start makes the audio session active as well, and either
/// may have wireless headphones to wake first. The sound is begun as the tap is answered, on a queue of its own, and nobody waits for it.
final class CompletionSoundPlayer: FeedbackOutput {
    /// Several players so completions in quick succession overlap instead of cutting each other off.
    private nonisolated static let poolSize = 3
    /// A sound that has waited this long for the one before it to begin says nothing of its tap any more: five tasks checked while the
    /// headphones wake are not five shots at once.
    nonisolated static let latest: TimeInterval = 0.6
    /// The unit tests run in the app itself, on a Mac somebody may be working at: there it plays, and nobody hears it. A
    /// screen test drives the app from outside, and asks for the same with `-muteSounds YES` (Debug builds only).
    nonisolated static let volume: Float = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "muteSounds") { return 0 }
        #endif
        return LaunchLocationQuestion.isTestHost ? 0 : 1
    }()

    private let soundURL: () -> URL?
    private let clock: @Sendable () -> TimeInterval
    private let waits: SoundWait
    private let voices: Voices

    /// `soundURL` is asked before every play, at the tap; nil means silence. `waits` hears how long a sound took to begin. `voice` and
    /// `clock`: the tests'.
    init(voice: @escaping @Sendable (URL) -> (any SoundVoice)? = CompletionSoundPlayer.systemVoice,
         clock: @escaping @Sendable () -> TimeInterval = { CACurrentMediaTime() }, waits: SoundWait = TapWatch.shared.sound, soundURL: @escaping () -> URL?) {
        self.soundURL = soundURL
        self.clock = clock
        self.waits = waits
        voices = Voices(make: voice)
    }

    private nonisolated static func systemVoice(_ url: URL) -> (any SoundVoice)? {
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.volume = volume
        return player
    }

    func prepare() {
        let url = soundURL()
        voices.queue.async { [voices] in voices.load(url) }
    }

    func play() {
        let url = soundURL(), asked = clock()
        voices.queue.async { [voices, clock, waits] in
            guard clock() - asked < Self.latest else { return }
            if voices.start(url) { waits.began(asked: asked, took: clock() - asked) }
        }
    }

    /// Loads, starts, and waits for it: whether a sound started (not with nothing to play). For the tests, which want to know.
    @discardableResult
    func start() -> Bool {
        let url = soundURL()
        return voices.queue.sync { voices.start(url) }
    }

    /// The players, on their queue alone.
    private final class Voices: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.trammells.hitlist.sound", qos: .userInteractive)
        private let make: @Sendable (URL) -> (any SoundVoice)?

        private struct Loaded: Equatable {
            let url: URL
            let modified: Date?
        }

        private var loaded: Loaded?
        private var pool: [any SoundVoice] = []
        private var next = 0
        private var didSetCategory = false
        private static let log = Logger(subsystem: "com.trammells.hitlist", category: "delight")

        init(make: @escaping @Sendable (URL) -> (any SoundVoice)?) { self.make = make }

        func load(_ url: URL?) {
            dispatchPrecondition(condition: .onQueue(queue))
            #if os(iOS)
            if !didSetCategory {
                didSetCategory = true
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
            }
            #endif
            guard let url else {
                loaded = nil
                pool = []
                return
            }
            let current = Loaded(url: url, modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
            guard current != loaded else { return }
            loaded = current
            next = 0
            pool = (0..<CompletionSoundPlayer.poolSize).compactMap { _ in make(url) }
            pool.forEach { $0.makeReady() }
            if pool.isEmpty {
                Self.log.error("Couldn't load the sound \(url.lastPathComponent, privacy: .public)")
            } else {
                Self.log.info("Loaded the sound \(url.lastPathComponent, privacy: .public)")
            }
        }

        @discardableResult
        func start(_ url: URL?) -> Bool {
            load(url)
            guard !pool.isEmpty else { return false }
            let voice = pool[next]
            next = (next + 1) % pool.count
            let started = voice.start()
            if !started { Self.log.error("The sound didn't start") }
            return started
        }
    }
}

/// iPhone: the one staccato bump (`TapHaptic`), the same as the "+" and the confirm pill. It was the
/// `.success` notification haptic, which taps twice (George, build 13: "just one staccato bump, not
/// two"). Mac: the trackpad's `.levelChange` tap.
final class CompletionHaptic: FeedbackOutput {
    #if os(iOS)
    func prepare() {
        TapHaptic.prepare()
    }

    func play() {
        // `CompletionFeedback` has already checked the haptics toggle.
        TapHaptic.bump()
    }
    #else
    func prepare() {}

    func play() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
    #endif
}
