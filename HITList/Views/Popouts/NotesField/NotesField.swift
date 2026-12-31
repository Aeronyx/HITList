import SwiftUI
import HITListCore

/// A task's description, written in as in any small text editor (round 44, brief 232; George: "should function as full mini-text
/// editors with bolding, bullet points, underlines, smart spacing"): bold, italic, underline, strikethrough, code, links, and bullets
/// and numbers of five levels. It shows the words and never a mark; what it reads and tells its owner is Markdown (`NotesText`).
///
/// Return makes a line, on the Mac too, and goes on with a list; ⌘Return is the owner's (`onSubmit`), and so is Esc (`onExit`). It grows with
/// the text to `maxLines` lines and then scrolls inside. `focus` is a plain binding like the title's (`TokenHighlightField.focus`), for the
/// same reason. The cards draw it in `NotesBox`, whose buttons (`NotesFormatBar`) find the text through `formatter`.
struct NotesField: View {
    let placeholder: String
    @Binding var text: String
    var focus: Binding<Bool>
    var formatter: NotesFormatter
    var place = NotesLook.Place.card
    var maxLines = 12
    /// A shared task its reader may not change: the words stand there, their links open.
    var isEditable = true
    /// How much of what stands under the words is to be in sight with the caret's line (the buttons).
    var foot: CGFloat = 0
    /// Esc, on the Mac. Told by the text itself and not left to SwiftUI's exit command, which on macOS 26 did not come to the card from here
    /// (GitHub's machine, round 45); nil leaves it to that.
    var onExit: (() -> Void)?
    var onSubmit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let look = NotesLook.current(place, typeSize: typeSize)
        NotesTextField(placeholder: placeholder, text: $text, look: look, maxLines: maxLines, isEditable: isEditable,
                       isFocused: focus.wrappedValue, formatter: formatter, foot: foot, onFocusChange: { report($0) }, onExit: onExit,
                       onSubmit: onSubmit)
            #if os(macOS)
            // As over the title: told nothing, SwiftUI shows the arrow over the words.
            .pointerStyle(.horizontalText)
            #endif
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.firstTextBaseline) { _ in look.font.ascender }
    }

    /// Marked, so the update it causes is not taken for the owner asking (`HighlightFocusReport`).
    private func report(_ focused: Bool) {
        var transaction = Transaction()
        transaction[HighlightFocusReport.self] = true
        withTransaction(transaction) { focus.wrappedValue = focused }
    }
}

/// What a link in a description opens: the web, a mail, a call, another app's place. Not a file or a script: a shared task's words come
/// from somebody else.
enum NotesLink {
    private static let refused: Set<String> = ["file", "javascript", "data", "vbscript", "about", "blob"]

    static func url(_ address: String) -> URL? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), !address.isEmpty else { return nil }
        // "example.org/a" and "example.org:8080" name no scheme (a scheme has no dot in practice): the web is meant.
        guard let scheme = url.scheme?.lowercased(), !scheme.contains(".") else { return URL(string: "https://" + address) }
        return refused.contains(scheme) ? nil : url
    }
}
