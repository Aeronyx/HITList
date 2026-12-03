import SwiftUI
import HITListCore

/// Completed's own search field (brief 212, item 4), at the top of the Completed screen on the iPhone and the Mac, in the
/// app's field style. Typing narrows Completed by search's rule (every word, in the title or the notes, whatever the
/// case or the accents) over every completed task, through the store (`CompletedSearch.predicate`), paged as before
/// (`CompletedPaging`). Empty, Completed is as it always was. Its text is the screen's own (`TaskListView`): leaving
/// Completed forgets it.
struct CompletedSearchField: View {
    @Binding var text: String

    static let placeholder = "Search completed"

    var body: some View {
        HITField(Self.placeholder, text: $text, systemImage: "magnifyingglass", clearable: true)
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
    static func completedSearch(_ text: String, card: Bool) -> Words {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = "No completed task matches ‘\(words)’."
        return card ? Words(title: "No matches", detail: line, symbol: "magnifyingglass") : Words(title: line)
    }
}
