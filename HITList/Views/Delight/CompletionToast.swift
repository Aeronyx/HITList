import SwiftUI
#if os(macOS)
import AppKit
#endif

/// "Completed ‘Title’ · Undo", a move's "Moved to Tomorrow · Undo" (brief 213) and a new task's "Added to Inbox · Open"
/// (brief 219): the whole pill is the button (George, build 13: "entirely clickable"), 48 pt tall and only as wide as its
/// text. A swipe sends it away without undoing or opening (`toastSwipe`). Callers place it: beside the iPhone's "+"
/// (`PopoutHost`), at the bottom-trailing corner of a Mac or iPad list (`completionToast`). Insert it with
/// `.transition(CompletionMotion.toastTransition(reduceMotion:))` so it enters with `HITMotion.enter` and
/// leaves with `exit`.
struct CompletionToast: View {
    /// Taller than build 13's 40 pt, so it reads as a button rather than a caption.
    static let height: CGFloat = 48
    /// The room to keep for one whose words may wrap: at the accessibility sizes, where its type has stopped growing, two lines.
    static func room(_ typeSize: DynamicTypeSize) -> CGFloat { typeSize.isAccessibilitySize ? 74 : height }
    /// Mac and iPad: content-sized up to this (about 60% of a typical list column); longer titles
    /// truncate in the middle. On the iPhone the space left of the "+" bounds it.
    static let panelMaxWidth: CGFloat = 360

    let message: String
    /// The message in fewer words, for a place too narrow for it (beside the iPhone's "+"). Before anything is cut the glyph goes, then
    /// these take over.
    var shorter: String?
    /// The glyph before the words: a completion's check, a move's calendar (brief 213), a new task's plus.
    var symbol = "checkmark.circle.fill"
    var symbolColor = Theme.accent
    /// What a tap does, in a word.
    var action = "Undo"
    /// What VoiceOver says it does.
    var hint = "Undoes this"
    /// ⌘Z on the Mac does it too: every toast that undoes, unless its owner has another use for the keys just now.
    var answersCommandZ = true
    /// ⌘Z on an iPad's or iPhone's keyboard does it too (Review Inbox, which is made for keys).
    var answersCommandZOnIOS = false
    /// At the accessibility text sizes (brief 213's second review, C2) the toast leaves out its glyph, its words may take
    /// two lines, and its type stops at `HITType.controlSizeCap`, so the words are never cut to a letter ("M · Undo",
    /// the move's) or to "…" alone (the completion's, which had the same fault at the largest size).
    var wrapsAtLargeSizes = true
    let onUndo: () -> Void
    /// A swipe sent the toast away; the owner clears it without undoing.
    var onDismiss: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two lines and no glyph (`wrapsAtLargeSizes`).
    private var wraps: Bool { wrapsAtLargeSizes && typeSize.isAccessibilitySize }
    /// At the largest ordinary size the glyph gives its room to the words: "Added to Inbox · Open" was 9 pt too wide for the
    /// place beside the iPhone 16's "+".
    private var showsGlyph: Bool { !wraps && typeSize < .xxxLarge }

    /// A capsule at 48 pt (a rounded rectangle whose radius is half that height is exactly `Capsule`'s shape); with two
    /// lines, the same 24 pt ends on a taller pill.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.height / 2) }

    var body: some View {
        Button(action: onUndo) { pill }
            .buttonStyle(ToastPressStyle())
            #if os(iOS)
            .keyboardShortcut(answersCommandZOnIOS ? KeyboardShortcut("z", modifiers: .command) : nil)
            #endif
            .commandZ(isEnabled: answersCommandZ, onUndo)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .toastSwipe(shows: message, onDismiss: onDismiss)
            .hoverCoversWhileHovered()
            .accessibilityLabel("\(message), \(action)")
            .accessibilityHint(hint)
    }

    /// The glyph, the words, the dot and the action on the elevated capsule.
    private var pill: some View {
        words
            .font(HITType.subheadline)
            .padding(.horizontal, 18)
            .padding(.vertical, wraps ? 8 : 0)
            .frame(minHeight: Self.height, maxHeight: wraps ? nil : Self.height)
            .background(Theme.elevated, in: shape)
            .overlay(shape.strokeBorder(Theme.separator))
            .contentShape(shape)
            .dynamicTypeSize(...(wraps ? HITType.controlSizeCap : .accessibility5))
    }

    @ViewBuilder
    private var words: some View {
        if let shorter, !wraps {
            ViewThatFits(in: .horizontal) {
                line(message, showsGlyph: showsGlyph)
                line(message, showsGlyph: false)
                line(shorter, showsGlyph: showsGlyph)
                line(shorter, showsGlyph: false)
            }
        } else {
            line(message, showsGlyph: showsGlyph)
        }
    }

    private func line(_ message: String, showsGlyph: Bool) -> some View {
        HStack(spacing: 8) {
            if showsGlyph {
                Image(systemName: symbol).foregroundStyle(symbolColor)
            }
            Text(message)
                .foregroundStyle(HITColor.text)
                .contentTransition(.numericText())
                .lineLimit(wraps ? 2 : 1)
                // The end of a long title goes, never the "Completed" in front: middle truncation read
                // "Complete…r the plants'" beside the iPhone "+" (brief 56).
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: wraps)
            Text("·").foregroundStyle(Theme.secondaryText)
            Text(action)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
                .layoutPriority(1)
        }
    }
}

/// The pill darkens and gives a little while pressed, like the "+".
private struct ToastPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    /// ⌘Z on the Mac undoes what the toast offers, but only while no text field or text view has focus in the window:
    /// with one focused, ⌘Z is its own undo (Edit → Undo) and the toast stays (brief 213's review, B1). SwiftUI's
    /// `keyboardShortcut` took the key before the field. Nothing on iOS.
    @ViewBuilder
    func commandZ(isEnabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        if isEnabled {
            self.background(CommandZCatcher(action: action).frame(width: 0, height: 0))
                .help("Undo (⌘Z)")
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The view that answers ⌘Z for a toast (`commandZ`): a key equivalent the window offers every view, taken only when
/// the window's first responder is not text being edited.
private struct CommandZCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: () -> Void = {}

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard Self.isCommandZ(event), !Self.textHasFocus(in: window) else { return false }
            action()
            return true
        }

        static func isCommandZ(_ event: NSEvent) -> Bool {
            // Command alone among the modifiers a shortcut uses: Caps Lock (and the function and numeric-pad flags) do
            // not make ⌘Z another key (brief 213's second review, C1).
            event.type == .keyDown && event.charactersIgnoringModifiers?.lowercased() == "z"
                && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        }

        /// A text field's field editor or a text view is the first responder. Not quick add's title, emptied by what was just added:
        /// it has nothing of its own to take back.
        static func textHasFocus(in window: NSWindow?) -> Bool {
            guard let text = window?.firstResponder as? NSText else { return false }
            return !(text is HighlightNSTextView && text.string.isEmpty && text.undoManager?.canUndo != true)
        }
    }
}
#endif
