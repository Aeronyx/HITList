import SwiftUI
#if os(macOS)
import AppKit
#endif

/// "Completed ‘Title’ · Undo", and a move's "Moved to Tomorrow · Undo" (brief 213): the whole pill is the Undo button
/// (George, build 13: "entirely clickable"; a move's too, the supervisor's ruling after the second review), 48 pt tall and only as wide as its text. Swiping it down or sideways puts it away without
/// undoing (`CompletionMotion.toastSwipe`). Callers place it: beside the iPhone's "+" (`PopoutHost`),
/// at the bottom-trailing corner of a Mac or iPad list (`completionToast`). Insert it with
/// `.transition(CompletionMotion.toastTransition(reduceMotion:))` so it enters with `HITMotion.enter` and
/// leaves with `exit`.
struct CompletionToast: View {
    /// Taller than build 13's 40 pt, so it reads as a button rather than a caption.
    static let height: CGFloat = 48
    /// Mac and iPad: content-sized up to this (about 60% of a typical list column); longer titles
    /// truncate in the middle. On the iPhone the space left of the "+" bounds it.
    static let panelMaxWidth: CGFloat = 360

    let message: String
    /// The glyph before the words: a completion's check, a move's calendar (brief 213).
    var symbol = "checkmark.circle.fill"
    /// What VoiceOver says Undo does.
    var hint = "Undoes the completion"
    /// At the accessibility text sizes (brief 213's second review, C2) the toast leaves out its glyph, its words may take
    /// two lines, and its type stops at `HITType.controlSizeCap`, so the words are never cut to a letter ("M · Undo",
    /// the move's) or to "…" alone (the completion's, which had the same fault at the largest size).
    var wrapsAtLargeSizes = true
    let onUndo: () -> Void
    /// A swipe put the toast away; the owner clears it without undoing.
    var onDismiss: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Where the finger has dragged the pill.
    @State private var drag: CGSize = .zero

    /// Two lines and no glyph (`wrapsAtLargeSizes`).
    private var wraps: Bool { wrapsAtLargeSizes && typeSize.isAccessibilitySize }

    /// A capsule at 48 pt (a rounded rectangle whose radius is half that height is exactly `Capsule`'s shape); with two
    /// lines, the same 24 pt ends on a taller pill.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.height / 2) }

    var body: some View {
        Button(action: onUndo) { pill }
            .buttonStyle(ToastPressStyle())
            .commandZ(onUndo)
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .offset(drag)
            .opacity(1 - min(1, hypot(drag.width, drag.height) / 160) * 0.6)
            // High priority: a drag takes over from the button once it moves, a tap stays an Undo.
            .highPriorityGesture(swipe)
            .accessibilityLabel("\(message), Undo")
            .accessibilityHint(hint)
            .accessibilityAction(named: "Dismiss", onDismiss)
    }

    /// The glyph, the words, the dot and "Undo" on the elevated capsule.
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

    private var words: some View {
        HStack(spacing: 8) {
            if !wraps {
                Image(systemName: symbol).foregroundStyle(Theme.accent)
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
            Text("Undo")
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
                .layoutPriority(1)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Down and sideways follow the finger; up only gives a little.
                let t = value.translation
                drag = CGSize(width: t.width, height: t.height > 0 ? t.height : t.height / 4)
            }
            .onEnded { value in
                switch CompletionMotion.toastSwipe(translation: value.translation, predicted: value.predictedEndTranslation) {
                case .stay:
                    withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { drag = .zero }
                case .away(let fling):
                    withAnimation(HITMotion.exit(reduceMotion: reduceMotion)) {
                        drag = fling
                        onDismiss()
                    }
                }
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
    func commandZ(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        self.background(CommandZCatcher(action: action).frame(width: 0, height: 0))
            .help("Undo (⌘Z)")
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

        /// A text field's field editor or a text view is the first responder.
        static func textHasFocus(in window: NSWindow?) -> Bool {
            window?.firstResponder is NSText
        }
    }
}
#endif
