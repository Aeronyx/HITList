import AppIntents
import Foundation

/// "Ask HITList": a request in plain words, answered in short plain text, without opening the app (brief 216).
///
/// It is for a shortcut an assistant may run. Claude Duet knows of a shortcut only its name and that it takes text, so
/// everything else is in the answer: with nothing asked, it says what can be. HITList's other actions are the person's own
/// and know nothing of @private; this one answers under Settings → Claude's rule and, with Claude integration off, says
/// only that (`ClaudeAsk`).
///
/// It gives text and no dialog: Shortcuts would put a dialog up on the Mac's screen while the person asks from their phone.
/// It has no App Shortcut tile: `HITListShortcuts` says why.
struct AskHITListIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask HITList"
    static let description: IntentDescription? = IntentDescription(
        "Answers a request in plain words, such as “today”, “find dentist”, “add Buy milk tomorrow 5pm” or “done Buy milk”, as text. Made for Claude Duet: it follows Settings → Claude in HITList, so tasks you keep from Claude stay out of it.",
        categoryName: "Tasks", searchKeywords: ["Claude", "Duet", "assistant"], resultValueName: "Answer")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Request", description: "What to ask, in plain words. Left empty, the answer says what can be asked and lists today.",
               inputOptions: String.IntentInputOptions(keyboardType: .default, capitalizationType: .none, multiline: true, autocorrect: false,
                                                       smartQuotes: false, smartDashes: false),
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var request: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Ask HITList \(\.$request)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: ClaudeAsk().answer(request))
    }
}
