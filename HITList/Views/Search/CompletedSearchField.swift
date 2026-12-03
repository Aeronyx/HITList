import SwiftUI
import HITListCore

/// Completed's own search field (brief 212, item 4), at the top of the Completed screen on the iPhone and the Mac, in the
/// app's field style. Typing narrows Completed by search's rule (every word, in the title or the notes, whatever the
/// case or the accents) over every completed task, through the store (`CompletedSearch.predicate`), paged as before
/// (`CompletedPaging`). Empty, Completed is as it always was. Its text is the screen's own (`TaskListView`): leaving
/// Completed forgets it.
struct CompletedSearchField: View {
    @Binding var text: String
    /// Opened by the Mac's or the iPad's "All N completed matches": the field takes the keyboard as it appears (review of
    /// 212, C4: the sidebar's field kept it, and the next keystroke went back to search). Read once, as the field is made,
    /// before Completed takes the words.
    @State private var takesKeyboard = CompletedSearchHandoff.focuses

    static let placeholder = "Search completed"

    var body: some View {
        HITField(Self.placeholder, text: $text, systemImage: "magnifyingglass", clearable: true, autofocus: takesKeyboard)
            #if os(iOS)
            .submitLabel(.search)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            // On the rows' edges, as Browse's field is on its cards' (the list's margin).
            .listMarginPadding()
            .padding(.top, HITSpacing.xs)
            .padding(.bottom, HITSpacing.s)
            .accessibilityIdentifier("completedSearchField")
    }
}

extension EmptyListWords {
    /// Completed narrowed by its field to nothing (brief 212): it says so, with the words it looked for.
    /// How much of the words the line quotes; longer words end in an ellipsis (second review of 212, C2: a 5,000-character
    /// word made a 5,000-character line).
    static let completedSearchQuoted = 40

    static func completedSearch(_ text: String, card: Bool) -> Words {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = words.count > completedSearchQuoted ? String(words.prefix(completedSearchQuoted)) + "…" : words
        let line = "No completed task matches ‘\(quoted)’."
        return card ? Words(title: "No matches", detail: line, symbol: "magnifyingglass") : Words(title: line)
    }
}
