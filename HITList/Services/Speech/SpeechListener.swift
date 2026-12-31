import SwiftUI
import HITListCore

/// What comes of the microphone while quick add listens.
enum SpeechEvent: Equatable, Sendable {
    /// The language's model is being fetched, the first time only. The microphone is off.
    case preparing
    /// From now on every word counts.
    case listening
    /// How loud it is, 0 to 1.
    case level(Double)
    /// All that was heard so far. A later one may correct an earlier one.
    case words(String)
}

/// One time of listening: `DeviceSpeech`, or a script in a test.
protocol SpeechSource: Sendable {
    /// Ends by itself once the last words after `finish()` have come. Whoever stops reading it switches the microphone off.
    var events: AsyncThrowingStream<SpeechEvent, Error> { get }
    /// The microphone goes off. What was said before is still turned into words.
    func finish()
}

/// Why nothing is heard, in one plain line for the card.
enum SpeechTrouble: Error, Equatable {
    case refused
    case noMicrophone
    /// The language's name, in the app's own language.
    case noLanguage(String)
    /// The model could not be fetched.
    case notReady
    case nothingHeard
    case failed

    var words: String {
        switch self {
        case .refused: "HITList isn’t allowed to use the microphone."
        case .noMicrophone: "No microphone found."
        case .noLanguage(let name): "Speech isn’t available in \(name)."
        case .notReady: "Speech needs the internet once, to get ready."
        case .nothingHeard: "No words heard. Try again."
        case .failed: "The microphone didn’t start. Try again."
        }
    }

    /// As the card says it, with the way to System Settings where that helps.
    var notice: QuickAddNotice {
        guard self == .refused else { return QuickAddNotice(words: words) }
        #if os(iOS)
        return QuickAddNotice(words: words, settings: URL(string: UIApplication.openSettingsURLString))
        #else
        return QuickAddNotice(words: words, settings: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"))
        #endif
    }
}

/// Quick add's microphone (round 44, brief 237; George: "Microphone access" as something HITList should have). It writes what it hears
/// into the title and never adds the task: the pill does. One for each card.
///
/// The title belongs to the person. The words are written only while it still holds what was last written here; one letter typed, or a
/// chip that writes its token, and nothing more comes.
@MainActor @Observable
final class SpeechListener {
    enum State: Equatable {
        case off
        /// Pressed: the person is being asked, or the microphone is being switched on.
        case opening
        case preparing
        case listening
        /// The microphone is off and the last words are on their way.
        case finishing
    }

    /// When it stops by itself.
    struct Timing {
        /// Nothing new for this long.
        var quiet: Duration = .seconds(2.5)
        /// Longer for the first word: a person thinks before they speak.
        var firstWord: Duration = .seconds(8)
        var longest: Duration = .seconds(60)
        /// How long the last words may take once the microphone is off.
        var lastWords: Duration = .seconds(2)
    }

    private(set) var state = State.off
    /// Read by the pill's bars alone, so a voice redraws nothing else.
    private(set) var level = 0.0
    private(set) var trouble: SpeechTrouble?

    var isOn: Bool { state != .off }

    /// Where the title's placeholder stands. It says "Listening…" from the moment a word would be heard, not from the press.
    var placeholder: String? {
        switch state {
        case .off, .opening: nil
        case .preparing: Self.gettingReady
        case .listening: "Listening…"
        case .finishing: "One moment…"
        }
    }

    static let gettingReady = "Getting speech ready…"

    @ObservationIgnored var timing = Timing()
    @ObservationIgnored private let open: @MainActor (_ names: [String]) -> SpeechSource
    @ObservationIgnored private var source: SpeechSource?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Stops it by itself; nil while nothing is waited for.
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var end = ContinuousClock.now
    @ObservationIgnored private var text: Binding<String>?
    @ObservationIgnored private var parser = QuickAddParser()
    /// What the title held when it began, and what it holds now.
    @ObservationIgnored private var before = ""
    @ObservationIgnored private var written = ""
    @ObservationIgnored private var hasHeard = false
    @ObservationIgnored private var afterwards: (() -> Void)?
    /// The last words of a task that was asked for with Return, when the next one was begun before they came: its title is no longer theirs
    /// to be written in, but they are its own.
    @ObservationIgnored private var last: String?
    @ObservationIgnored private var stoppedByItself = false

    init(open: (@MainActor (_ names: [String]) -> SpeechSource)? = nil) {
        self.open = open ?? { Self.road($0) }
    }

    /// What a card listens with. A process that hosts tests hears nothing: the microphone would put a system question on the screen of
    /// whoever runs them.
    static var road: @MainActor (_ names: [String]) -> SpeechSource = { names in
        #if DEBUG
        if let script = ScriptedSpeech.asked() { return script }
        #endif
        return ModelContainerFactory.hostsTests ? SilentSpeech() : DeviceSpeech(names: names)
    }

    // MARK: Begin and end

    /// Listens for `text`, the card's title. The parser's Groups and labels are what the transcriber is told to expect.
    func start(in text: Binding<String>, parser: QuickAddParser) {
        guard state == .off else { return }
        trouble = nil
        self.text = text
        self.parser = parser
        before = text.wrappedValue
        written = before
        last = nil
        hasHeard = false
        stoppedByItself = false
        state = .opening
        let source = open(parser.knownProjects + parser.knownLabels)
        self.source = source
        reading = Task { [weak self] in
            do {
                for try await event in source.events {
                    // A card that went without a word leaves no microphone on behind it.
                    guard let self, !Task.isCancelled else { return source.finish() }
                    self.take(event)
                }
                guard !Task.isCancelled else { return }
                self?.ended(nil)
            } catch {
                guard !Task.isCancelled else { return }
                self?.ended(error)
            }
        }
    }

    /// The person is done: the microphone goes off, and the last words still come.
    func stop() {
        switch state {
        case .off, .finishing: break
        case .opening, .preparing: cancel()
        case .listening:
            state = .finishing
            level = 0
            source?.finish()
            wait(timing.lastWords) { $0.settle() }
        }
    }

    /// `act`, once the title has the last words: at once when it doesn't listen. The pill or Return while words are still on their way must
    /// not add half a sentence.
    func whenDone(_ act: @escaping () -> Void) {
        if state == .opening || state == .preparing { cancel() }
        // Asked for a second time, with the next task typed: the one before it goes in with the words it has.
        if afterwards != nil, let text, text.wrappedValue != written { settle() }
        guard isOn else { return act() }
        afterwards = act
        stop()
    }

    /// Off at once. What is in the title stays as it is, and nothing more is written.
    func cancel() {
        guard isOn else { return }
        reading?.cancel()
        source?.finish()
        close()
    }

    /// Off at once, and what was asked for is done with the words there are: the last ones take too long, or the card goes (to another
    /// list, with the window). Whoever pressed Return has added the task.
    func settle() {
        guard isOn else { return }
        let act = asked()
        cancel()
        act?()
    }

    /// What was asked for while words were on their way: with the task's own words in the title, and then what was typed after them back
    /// in it, for the next one.
    private func asked() -> (() -> Void)? {
        guard let then = afterwards, let text, isWaited(for: text.wrappedValue), text.wrappedValue != written || last != nil else { return afterwards }
        let title = last ?? written, next = String(text.wrappedValue.dropFirst(written.count).drop { $0.isWhitespace })
        // Nothing was said after all: what is typed is the first task.
        guard !title.isEmpty else { return nil }
        return {
            text.wrappedValue = title
            then()
            if !next.isEmpty, text.wrappedValue.isEmpty { text.wrappedValue = next }
        }
    }

    /// The card's title changed. By anyone but the microphone, and it stops.
    func titleChanged(to text: String) {
        if isOn, text != written, !isWaited(for: text) { cancel() }
        if trouble != nil, !text.isEmpty { trouble = nil }
    }

    /// Somebody typed: the title is theirs. But with Return already pressed, what is typed after the words begins the next task, and the
    /// one before it still gets its last words.
    private func isWaited(for now: String) -> Bool { afterwards != nil && now.hasPrefix(written) }

    func forgetTrouble() { trouble = nil }

    // MARK: What comes

    private func take(_ event: SpeechEvent) {
        switch event {
        case .preparing:
            state = .preparing
        case .listening:
            state = .listening
            end = .now + timing.longest
            stopAfter(timing.firstWord)
        case .level(let now):
            if state == .listening { level = now }
        case .words(let heard):
            hear(heard)
        }
    }

    private func hear(_ heard: String) {
        guard let text, let title = Self.title(from: heard, parser: parser) else { return }
        let words = before.trimmingCharacters(in: .whitespaces)
        let whole = words.isEmpty ? title : words + " " + title
        hasHeard = true
        // Asked now, not at the next draw: a letter typed since then is never written over.
        guard text.wrappedValue == written else {
            if isWaited(for: text.wrappedValue) { last = whole } else { cancel() }
            return
        }
        guard whole != written else { return }
        written = whole
        text.wrappedValue = whole
        if state == .listening { stopAfter(timing.quiet) }
    }

    /// Spoken words as the ring's are read (`StreamInbox.check`), and with the marks a transcriber makes read as quick add reads them.
    static func title(from heard: String, parser: QuickAddParser) -> String? {
        guard let said = SpokenTask.text(from: heard) else { return nil }
        let readable = QuickAddParser.clocksReadable(in: IntentActions.dictationNormalized(said))
        return parser.capitalizingTitle(in: parser.droppingPause(in: readable))
    }

    private func ended(_ error: Error?) {
        let isOver = state == .finishing, act = asked()
        close()
        defer { act?() }
        if let error, !(error is CancellationError) {
            // Words that came before a fault are the person's: nothing to excuse.
            if !hasHeard { trouble = error as? SpeechTrouble ?? .failed }
        } else if !hasHeard, stoppedByItself, isOver {
            trouble = .nothingHeard
        }
        // Not while it listens: VoiceOver would be written down too.
        if hasHeard { AccessibilityNotification.Announcement(written).post() }
    }

    private func close() {
        limit?.cancel()
        limit = nil
        reading = nil
        source = nil
        text = nil
        afterwards = nil
        last = nil
        level = 0
        state = .off
    }

    // MARK: By itself

    private func stopAfter(_ quiet: Duration) {
        let left = ContinuousClock.now.duration(to: end)
        wait(min(quiet, left)) { listener in
            listener.stoppedByItself = true
            listener.stop()
        }
    }

    private func wait(_ time: Duration, then act: @escaping @MainActor (SpeechListener) -> Void) {
        limit?.cancel()
        limit = Task { [weak self] in
            guard (try? await Task.sleep(for: time)) != nil, let self else { return }
            act(self)
        }
    }
}

/// Hears nothing and says so at once: what a process that hosts tests gets.
struct SilentSpeech: SpeechSource {
    let events = AsyncThrowingStream<SpeechEvent, Error> { $0.finish(throwing: CancellationError()) }
    func finish() {}
}
