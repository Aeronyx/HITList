import AVFoundation
import OSLog
import Speech

/// Where the sound comes from: the microphone (`MicrophoneFeed`), or a recording in a test.
protocol SoundFeed: Sendable {
    /// Whether it may be used; asks the person the first time.
    func isAllowed() async -> Bool
    /// Hands over the sound piece by piece, one after another, on a thread of its own. `ended`: no more comes, whoever stopped it.
    func start(take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) async throws
    func stop()
}

/// Speech into words, on this device (iOS and macOS 26's `SpeechAnalyzer`; never `SFSpeechRecognizer`, which may send the sound to
/// Apple). One for each time of listening.
final class DeviceSpeech: SpeechSource {
    let events: AsyncThrowingStream<SpeechEvent, Error>
    private let feed: SoundFeed

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "speech")

    /// `names`: Groups and labels, which no transcriber would guess.
    init(names: [String], feed: SoundFeed = MicrophoneFeed(), language: Locale = DeviceSpeech.language) {
        let (events, out) = AsyncThrowingStream<SpeechEvent, Error>.makeStream()
        self.events = events
        self.feed = feed
        let work = Task.detached(priority: .userInitiated) {
            do {
                try await Self.listen(to: feed, names: names, language: language, out: out)
                out.finish()
            } catch {
                feed.stop()
                Self.log.notice("listening ended: \(String(describing: error), privacy: .public)")
                out.finish(throwing: error)
            }
        }
        out.onTermination = { reason in
            guard case .cancelled = reason else { return }
            work.cancel()
            feed.stop()
        }
    }

    func finish() { feed.stop() }

    /// The language the person speaks: the first of their own, not the one the app is written in.
    static var language: Locale { Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier) }

    private static func listen(to feed: SoundFeed, names: [String], language: Locale,
                               out: AsyncThrowingStream<SpeechEvent, Error>.Continuation) async throws {
        // The question first, and nothing else before it: it is what the press was for.
        guard await feed.isAllowed() else { throw SpeechTrouble.refused }
        guard let transcriber = await Transcriber.best(for: language) else {
            throw SpeechTrouble.noLanguage(Locale.current.localizedString(forLanguageCode: language.language.languageCode?.identifier ?? "")
                                           ?? "your language")
        }
        let modules = [transcriber.module]
        // Nil when the model is here. Asked every time: it is also what keeps the model for HITList.
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
                out.yield(.preparing)
                try await request.downloadAndInstall()
            }
        } catch {
            log.notice("no model for \(language.identifier, privacy: .public): \(String(describing: error), privacy: .public)")
            try Task.checkCancellation()
            throw SpeechTrouble.notReady
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw SpeechTrouble.notReady }
        try Task.checkCancellation()

        // The microphone before the transcriber: what is said while the model loads waits in the intake.
        let intake = SpeechIntake(format: format) { out.yield(.level($0)) }
        try await feed.start(take: intake.take, ended: intake.end)
        out.yield(.listening)

        // Kept a while after use, so the second task is heard at once.
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        do {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(names.prefix(mostNames))
            try await analyzer.setContext(context)
            async let words: Void = transcriber.read { out.yield(.words($0)) }
            // Until the feed ends, by a press or by itself.
            if let last = try await analyzer.analyzeSequence(intake.inputs) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            try await words
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    /// More names than this only slow the transcriber down.
    private static let mostNames = 100
}

/// Apple's two transcribers on the device behind one door.
///
/// `DictationTranscriber`, the keyboard's, is asked first. Sixty recordings of fifteen tasks in four voices (macOS 27.2, brief 237): it
/// wrote every time as a clock ("5:30 PM", "8 AM") and a word within 0.4 s of its being said; `SpeechTranscriber`, made for meetings,
/// wrote "5.30 p.m.", "745 p.m." and "8 and M", and came once a second.
enum Transcriber {
    case dictation(DictationTranscriber)
    case speech(SpeechTranscriber)

    var module: any SpeechModule {
        switch self {
        case .dictation(let transcriber): transcriber
        case .speech(let transcriber): transcriber
        }
    }

    /// The first whose model is on this device; with none, the first that knows the language, to be fetched.
    static func best(for language: Locale) async -> Transcriber? {
        var known: [Transcriber] = []
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            known.append(.dictation(DictationTranscriber(locale: locale, preset: .progressiveShortDictation)))
        }
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            known.append(.speech(SpeechTranscriber(locale: locale, preset: .progressiveTranscription)))
        }
        for transcriber in known where await AssetInventory.status(forModules: [transcriber.module]) == .installed { return transcriber }
        return known.first
    }

    /// `hear` gets everything heard so far, each time more of it is known.
    func read(_ hear: @Sendable (String) -> Void) async throws {
        var heard = Heard()
        switch self {
        case .dictation(let transcriber):
            for try await result in transcriber.results { hear(heard.adding(String(result.text.characters), isFinal: result.isFinal)) }
        case .speech(let transcriber):
            for try await result in transcriber.results { hear(heard.adding(String(result.text.characters), isFinal: result.isFinal)) }
        }
    }

    /// What is settled, and after it the guess that the next result replaces.
    struct Heard: Equatable {
        private var settled = ""

        mutating func adding(_ text: String, isFinal: Bool) -> String {
            let all = settled + text
            if isFinal { settled = all }
            return all
        }
    }
}

/// The pieces of sound on their way to the transcriber: in the form it reads, and how loud each is. Called by one thread at a time.
final class SpeechIntake: @unchecked Sendable {
    let inputs: AsyncStream<AnalyzerInput>
    private let out: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private let hearLevel: @Sendable (Double) -> Void
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, level: @escaping @Sendable (Double) -> Void) {
        (inputs, out) = AsyncStream<AnalyzerInput>.makeStream()
        self.format = format
        hearLevel = level
    }

    @Sendable func take(_ buffer: AVAudioPCMBuffer) {
        hearLevel(Self.level(of: buffer))
        if let converted = converted(buffer) { out.yield(AnalyzerInput(buffer: converted)) }
    }

    @Sendable func end() { out.finish() }

    /// A copy, always: the engine uses a buffer again.
    private func converted(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        // The format changes when headphones come or go.
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // Else its first piece is short, and every time after it is off.
            converter?.primeMethod = .none
        }
        guard let converter, buffer.frameLength > 0 else { return nil }
        let frames = (Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 16) else { return nil }
        var isGiven = false
        var fault: NSError?
        let status = converter.convert(to: result, error: &fault) { _, state in
            state.pointee = isGiven ? .noDataNow : .haveData
            defer { isGiven = true }
            return isGiven ? nil : buffer
        }
        return status == .error || result.frameLength == 0 ? nil : result
    }

    /// 0 for a quiet room, 1 for a voice close by: the loudness from −50 to −14 dB, which is how a voice is spread.
    static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index * buffer.stride] * samples[index * buffer.stride] }
        let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-10)
        return min(max((decibels + 50) / 36, 0), 1)
    }
}
