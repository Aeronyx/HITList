import Foundation
import AVFoundation
import OSLog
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

    func taskCompleted() {
        let playSound = isSoundEnabled, playHaptic = areHapticsEnabled
        if playSound { sound.play() }
        if playHaptic { haptics.play() }
        Self.log.debug("Completion feedback: sound \(playSound), haptic \(playHaptic)")
    }

    /// A person added a task in quick add (`QuickAddPopout.save`): the sound alone, once, however many were added. The
    /// iPhone's haptic is the tap of the card's pill, and stays the only one.
    func taskAdded() {
        adds += 1
        addSound.play()
    }
}

/// Plays the sound chosen (`CompletionSound`, `AddSound`), loading it on first use and again whenever the choice (or
/// the custom file) changes. Played in the ambient audio category, so the ring/silent switch mutes it
/// and it mixes with music instead of pausing it.
final class CompletionSoundPlayer: FeedbackOutput {
    /// Several players so completions in quick succession overlap instead of cutting each other off.
    private static let poolSize = 3
    /// The unit tests run in the app itself, on a Mac somebody may be working at: there it plays, and nobody hears it. A
    /// screen test drives the app from outside, and asks for the same with `-muteSounds YES` (Debug builds only).
    static let volume: Float = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "muteSounds") { return 0 }
        #endif
        return LaunchLocationQuestion.isTestHost ? 0 : 1
    }()

    private struct Loaded: Equatable {
        let url: URL
        let modified: Date?
    }

    private let soundURL: () -> URL?
    private var loaded: Loaded?
    private var players: [AVAudioPlayer] = []
    private var next = 0
    private var didSetCategory = false

    /// `soundURL` is asked before every play; nil means silence.
    init(soundURL: @escaping () -> URL?) {
        self.soundURL = soundURL
    }

    func prepare() {
        #if os(iOS)
        if !didSetCategory {
            didSetCategory = true
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        }
        #endif
        guard let url = soundURL() else {
            loaded = nil
            players = []
            return
        }
        let current = Loaded(url: url, modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
        guard current != loaded else { return }
        loaded = current
        next = 0
        players = (0..<Self.poolSize).compactMap { _ in try? AVAudioPlayer(contentsOf: url) }
        players.forEach {
            $0.volume = Self.volume
            $0.prepareToPlay()
        }
        let log = Logger(subsystem: "com.trammells.hitlist", category: "delight")
        if players.isEmpty {
            log.error("Couldn't load the sound \(url.lastPathComponent, privacy: .public)")
        } else {
            log.info("Loaded the sound \(url.lastPathComponent, privacy: .public)")
        }
    }

    func play() {
        start()
    }

    /// `play()`, and whether a sound started: not with nothing to play.
    @discardableResult
    func start() -> Bool {
        prepare()
        guard !players.isEmpty else { return false }
        let player = players[next]
        next = (next + 1) % players.count
        player.currentTime = 0
        let started = player.play()
        if !started {
            Logger(subsystem: "com.trammells.hitlist", category: "delight").error("The sound didn't start")
        }
        return started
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
