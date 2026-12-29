#if DEBUG
import Foundation

/// Debug-only `-speechScript "Buy|Buy milk|Buy milk tomorrow at 4 PM"`: pressing quick add's microphone hears these words, one after
/// another, with a voice that rises and falls, and touches no microphone. For pictures and UI tests: a simulator would ask for the
/// Mac's. `-speechScript refused` and `-speechScript preparing` show those two.
final class ScriptedSpeech: SpeechSource {
    let events: AsyncThrowingStream<SpeechEvent, Error>
    private let out: AsyncThrowingStream<SpeechEvent, Error>.Continuation

    static func asked(_ defaults: UserDefaults = .standard) -> ScriptedSpeech? {
        defaults.string(forKey: "speechScript").map(ScriptedSpeech.init)
    }

    init(_ script: String) {
        (events, out) = AsyncThrowingStream<SpeechEvent, Error>.makeStream()
        let out = out
        let work = Task.detached {
            switch script {
            case "refused": return out.finish(throwing: SpeechTrouble.refused)
            case "preparing":
                out.yield(.preparing)
                return
            default: break
            }
            out.yield(.listening)
            for words in script.split(separator: "|") {
                for step in 0..<4 {
                    out.yield(.level([0.35, 0.8, 0.55, 0.95][step]))
                    try await Task.sleep(for: .milliseconds(100))
                }
                out.yield(.words(String(words)))
            }
            out.yield(.level(0.05))
        }
        out.onTermination = { _ in work.cancel() }
    }

    func finish() { out.finish() }
}
#endif
