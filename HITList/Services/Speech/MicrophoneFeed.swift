import AVFoundation
import OSLog

/// The microphone, while quick add listens. It only takes sound in: HITList makes none of its own when it begins or ends (George,
/// brief 55). One for each time of listening; everything it does to the audio system waits on that, so it does it on a queue of its own.
final class MicrophoneFeed: SoundFeed, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.trammells.hitlist.microphone", qos: .userInitiated)
    // Touched on `queue` alone.
    private var engine: AVAudioEngine?
    private var take: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var ended: (@Sendable () -> Void)?
    private var watches: [NSObjectProtocol] = []
    private var isOpen = false
    private var isStopped = false
    private var restarts = 0

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "speech")

    func isAllowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func start(take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                done.resume(with: Result {
                    // Stopped before it began: a second press while the audio system woke up.
                    guard !self.isStopped else { return ended() }
                    self.take = take
                    self.ended = ended
                    try self.open()
                })
            }
        }
    }

    func stop() { queue.async { self.close() } }

    private func open() throws {
        isOpen = true
        #if os(iOS)
        // Music pauses while it listens (it would be written down) and goes on after. Without Bluetooth's microphone: switching to it
        // takes a second, and the phone is in the hand that pressed.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)
        try session.setActive(true)
        #endif
        watch()
        try listen()
    }

    private func listen() throws {
        #if os(macOS)
        // A Mac may have none, and the engine ends the app when asked for one that isn't there.
        guard AVCaptureDevice.default(for: .audio) != nil else { throw SpeechTrouble.noMicrophone }
        #endif
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let take else { throw SpeechTrouble.noMicrophone }
        // No format asked for: one that no longer fits the microphone would end the app, and the intake takes any.
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in take(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    /// Headphones that come or go stop the engine; a call takes the microphone away.
    private func watch() {
        let center = NotificationCenter.default
        watches.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] note in
            guard let self, let changed = note.object as? AVAudioEngine else { return }
            self.queue.async { self.changed(changed) }
        })
        #if os(iOS)
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            watches.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                if type != .ended { self?.stop() }
            })
        }
        #endif
    }

    /// Listens on with the microphone there is now. A few times: a set that will not stay ends it.
    private func changed(_ engine: AVAudioEngine) {
        guard !isStopped, engine === self.engine, !engine.isRunning else { return }
        restarts += 1
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
        do {
            guard restarts <= 3 else { throw SpeechTrouble.noMicrophone }
            try listen()
        } catch {
            Self.log.notice("the microphone changed and is gone: \(String(describing: error), privacy: .public)")
            close()
        }
    }

    private func close() {
        guard !isStopped else { return }
        isStopped = true
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        ended?()
        take = nil
        ended = nil
        #if os(iOS)
        guard isOpen else { return }
        // As every sound of HITList's expects it (`CompletionSoundPlayer`): the silent switch mutes them, and they mix with music.
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient)
        Task { @MainActor in HingeCreak.shared.soundIsBack() }
        #endif
    }
}
