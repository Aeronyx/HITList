import SwiftUI
#if os(macOS)
import AppKit
#endif

/// "Completed ‘Title’ · Undo", and a move's "Moved to Tomorrow · Undo" (brief 213): the whole pill is the Undo button (George, build 13: "entirely
/// clickable"), 48 pt tall and only as wide as its text. Swiping it down or sideways puts it away without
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
    /// A move's toast (brief 213's review, B2): only its "Undo" takes a touch or a click; everywhere else on the pill
    /// they pass through to the list beneath, so a swipe on the row it lies over moves that row. It has no swipe of its
    /// own: it goes after its lifetime or when the next toast replaces it. A completion's toast (false) is the Undo
    /// all over, and a swipe puts it away.
    var undoOnly = false
    let onUndo: () -> Void
    /// A swipe put the toast away; the owner clears it without undoing.
    var onDismiss: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the finger has dragged the pill.
    @State private var drag: CGSize = .zero

    /// Where "Undo" sits in the pill, for VoiceOver's and a test's tap on the one element (`undoOnly`).
    @State private var undoCenter = CGPoint.zero

    var body: some View {
        if undoOnly { undoOnlyPill } else { wholePill }
    }

    /// A move's pill: the words drawn, not touched; "Undo" a button the pill's full height (48 pt) with its padding.
    private var undoOnlyPill: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
                .allowsHitTesting(false)
            Text(message)
                .foregroundStyle(HITColor.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .allowsHitTesting(false)
            Text("·").foregroundStyle(Theme.secondaryText)
                .allowsHitTesting(false)
            Button(action: onUndo) {
                Text("Undo")
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                    .padding(.leading, 6)
                    .padding(.trailing, 18)
                    .frame(height: Self.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ToastPressStyle())
            .layoutPriority(1)
            .onGeometryChange(for: CGPoint.self) { proxy in
                let frame = proxy.frame(in: .named(Self.space))
                return CGPoint(x: frame.midX, y: frame.midY)
            } action: { undoCenter = $0 }
        }
        .font(HITType.subheadline)
        .padding(.leading, 18)
        .frame(height: Self.height)
        .background { Capsule().fill(Theme.elevated).allowsHitTesting(false) }
        .overlay { Capsule().strokeBorder(Theme.separator).allowsHitTesting(false) }
        .coordinateSpace(.named(Self.space))
        .commandZ(onUndo)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        // One element for VoiceOver, as the completion's: its words and Undo; activating it is the Undo.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(message), Undo")
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityActivationPoint(undoCenter)
        .accessibilityAction { onUndo() }
    }

    private static let space = "moveToast"

    private var wholePill: some View {
        Button(action: onUndo) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Theme.accent)
                Text(message)
                    .foregroundStyle(HITColor.text)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    // The end of a long title goes, never the "Completed" in front: middle truncation read
                    // "Complete…r the plants'" beside the iPhone "+" (brief 56).
                    .truncationMode(.tail)
                Text("·").foregroundStyle(Theme.secondaryText)
                Text("Undo")
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accent)
                    .layoutPriority(1)
            }
            .font(HITType.subheadline)
            .padding(.horizontal, 18)
            .frame(height: Self.height)
            .background(Theme.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.separator))
            .contentShape(Capsule())
        }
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
            event.type == .keyDown && event.charactersIgnoringModifiers?.lowercased() == "z"
                && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        }

        /// A text field's field editor or a text view is the first responder.
        static func textHasFocus(in window: NSWindow?) -> Bool {
            window?.firstResponder is NSText
        }
    }
}
#endif
