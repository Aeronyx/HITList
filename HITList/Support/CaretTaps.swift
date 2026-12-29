#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A tap in text puts the caret where the finger landed (brief 220; George, 2026-12-26: "selecting the text of the task
/// to edit kept selecting a word instead of initially placing my cursor somewhere that I wanted to edit").
///
/// UIKit puts the caret at the nearest word's edge, and a second tap in that word, by someone still aiming, opens Select
/// and Select All or selects the whole word. So one recognizer on each window watches taps that land in a text field or
/// a text view, lets UIKit do all it does (the keyboard, the double tap that selects a word, the menu on the caret), and
/// then puts the caret at the letter under the finger. It takes no touch from anything.
///
/// It leaves alone: a tap on a quick-add highlight (that switches the highlight off) or on a description's link (that opens
/// it), the second tap of a double tap, a tap on a selection, an input method's composition and a pointer's click (UIKit
/// places those exactly). A tap on the caret itself is how the Paste menu is asked for: UIKit brings it only while the caret is at a word's edge, so inside a
/// word the caret is put back where it was and the same menu is brought from here.
@MainActor
final class CaretTaps: NSObject, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
    static let shared = CaretTaps()

    private var observer: NSObjectProtocol?
    /// Counts the fingers that came down on text, so what a tap still has to do (its caret, its menu) goes with the next one.
    private var touches = 0

    /// At launch: every window of the app gets the recognizer as it becomes key (the app's own; a sheet is in it).
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil,
                                                          queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                if let window = note.object as? UIWindow { self?.install(on: window) }
            }
        }
    }

    func install(on window: UIWindow) {
        guard !(window.gestureRecognizers ?? []).contains(where: { $0 is Tap }) else { return }
        let tap = Tap(target: self, action: #selector(tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    /// The tap with what the finger came down on.
    final class Tap: UITapGestureRecognizer {
        weak var input: (UIView & UITextInput)?
        /// Which finger on text it was (`CaretTaps.touches`).
        var number = 0
        /// In the input's own coordinates, as the finger came down: the keyboard may move the view before it lifts.
        var point: CGPoint = .zero
        /// What stood there then.
        var before = Before.nothing
        /// Where and when it came down and lifted, on the screen: a finger that wandered or stayed was moving the caret,
        /// holding the loupe or scrolling, which UIKit's recognizer still calls a tap (it allows some 40 pt and any time).
        /// The touch's own times: this app may hear of it late.
        var down: Contact?, up: Contact?

        struct Contact: Equatable {
            var place: CGPoint
            var time: TimeInterval
        }

        static let reach: CGFloat = 10
        /// On the caret itself a finger that moves takes it along, and a letter is some 9 pt wide.
        static let reachOnTheCaret: CGFloat = 4
        static let longest: TimeInterval = 0.4

        var wasATap: Bool {
            guard let down, let up else { return true }
            var reach = Self.reach
            if case .caret(let caret, _) = before, CaretTaps.isOn(caret, point) { reach = Self.reachOnTheCaret }
            return hypot(up.place.x - down.place.x, up.place.y - down.place.y) <= reach && up.time - down.time <= Self.longest
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = touches.first { up = Contact(place: touch.location(in: nil), time: touch.timestamp) }
            super.touchesEnded(touches, with: event)
        }
    }

    /// The input as the finger came down.
    enum Before: Equatable {
        /// It did not have the keyboard.
        case nothing
        /// The caret: where it was drawn, and the letters before it.
        case caret(CGRect, Int)
        case selection
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let tap = recognizer as? Tap, touch.type == .direct, let input = Self.textInput(under: touch.view) else { return false }
        let point = touch.location(in: input)
        if let title = input as? HighlightUITextView, title.run(at: point) != nil { return false }
        if let notes = input as? NotesUITextView, notes.link(under: point) != nil { return false }
        touches += 1
        // A finger that stops the text, or the page it stands on, still gliding from the last one: it wants nothing else.
        if Self.isGliding(input) { return false }
        // The second tap of a double tap: its word is wanted, and the first one's turn, if it is still to come, is off.
        if touch.tapCount > 1 { return false }
        tap.input = input
        tap.number = touches
        tap.point = point
        tap.down = Tap.Contact(place: touch.location(in: nil), time: touch.timestamp)
        tap.up = nil
        tap.before = Self.before(input)
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func tapped(_ tap: Tap) {
        guard tap.state == .ended, let input = tap.input, tap.wasATap else { return }
        let point = tap.point, before = tap.before
        // After UIKit's own tap, whichever of the two recognizers ran first; not once a second finger has come down, which by
        // then may have selected its word.
        let mine = tap.number
        DispatchQueue.main.async { [weak self, weak input] in
            guard let self, let input, self.touches == mine else { return }
            self.settle(input, at: point, before: before)
        }
    }

    private static func isGliding(_ view: UIView) -> Bool {
        sequence(first: view, next: \.superview).contains { ($0 as? UIScrollView)?.isDecelerating == true }
    }

    /// The text field or text view that holds `view`, if it is one that can be edited.
    static func textInput(under view: UIView?) -> (UIView & UITextInput)? {
        var next = view
        while let view = next {
            if let field = view as? UITextField { return field.isEnabled ? field : nil }
            if let text = view as? UITextView { return text.isEditable ? text : nil }
            next = view.superview
        }
        return nil
    }

    static func before(_ input: UIView & UITextInput) -> Before {
        guard input.isFirstResponder, let range = input.selectedTextRange else { return .nothing }
        guard range.isEmpty else { return .selection }
        return .caret(input.caretRect(for: range.start), input.offset(from: input.beginningOfDocument, to: range.start))
    }

    /// How near the caret a tap is a tap on it.
    static let caretReach = CGSize(width: 10, height: 6)

    static func isOn(_ caret: CGRect, _ point: CGPoint) -> Bool {
        guard !caret.isNull, !caret.isInfinite else { return false }
        return caret.insetBy(dx: -caretReach.width, dy: -caretReach.height).contains(point)
    }

    /// What is left to do once UIKit has had the tap.
    enum Outcome: Equatable {
        /// UIKit's own is right: a tap on a selection it kept, a tap on the caret it answers with its menu.
        case leave
        /// The caret goes to this letter.
        case place(Int)
        /// A tap on a caret inside a word, which UIKit moved off or turned into a selection: back, and its menu.
        case menu(at: Int)
    }

    /// `selected`: the selection UIKit left; `nearest`: the letter under the finger.
    static func outcome(at point: CGPoint, before: Before, selected: NSRange, nearest: Int) -> Outcome {
        switch before {
        case .selection where selected.length > 0:
            return .leave
        case .caret(let caret, let offset) where isOn(caret, point):
            return selected == NSRange(location: offset, length: 0) ? .leave : .menu(at: offset)
        default:
            return selected == NSRange(location: nearest, length: 0) ? .leave : .place(nearest)
        }
    }

    private func settle(_ input: UIView & UITextInput, at point: CGPoint, before: Before) {
        guard input.isFirstResponder, input.markedTextRange == nil, let now = input.selectedTextRange,
              let position = input.closestPosition(to: point) else { return }
        let start = input.beginningOfDocument
        let selected = NSRange(location: input.offset(from: start, to: now.start), length: input.offset(from: now.start, to: now.end))
        let outcome = Self.outcome(at: point, before: before, selected: selected, nearest: input.offset(from: start, to: position))
        #if DEBUG
        if ProcessInfo.processInfo.environment["HITLIST_CARET_LOG"] != nil {
            NSLog("CARET uikit %d+%d before %@ -> %@", selected.location, selected.length, String(describing: before), String(describing: outcome))
        }
        #endif
        switch outcome {
        case .leave: break
        case .place(let offset): Self.put(input, at: offset)
        case .menu(let offset):
            Self.put(input, at: offset)
            presentMenu(on: input, at: offset)
        }
    }

    private static func put(_ input: UIView & UITextInput, at offset: Int) {
        guard let position = input.position(from: input.beginningOfDocument, offset: offset) else { return }
        input.selectedTextRange = input.textRange(from: position, to: position)
    }

    // MARK: The menu on a caret inside a word

    /// Long enough to know that the tap was not the first of a double tap, which selects the word.
    static let menuDelay: Duration = .milliseconds(350)

    private func presentMenu(on input: UIView & UITextInput, at offset: Int) {
        let mine = touches
        Task { @MainActor [weak self, weak input] in
            try? await Task.sleep(for: Self.menuDelay)
            guard let self, self.touches == mine, let input, case .caret(let caret, offset) = Self.before(input) else { return }
            let interaction = input.interactions.lazy.compactMap { $0 as? UIEditMenuInteraction }.first { $0.delegate === self }
                ?? {
                    let new = UIEditMenuInteraction(delegate: self)
                    input.addInteraction(new)
                    return new
                }()
            self.menuCaret = caret
            self.menuGoes = [UITextView.textDidChangeNotification, UITextField.textDidChangeNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: input, queue: .main) { [weak interaction] _ in
                    MainActor.assumeIsolated { interaction?.dismissMenu() }
                }
            }
            interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: caret.midX, y: caret.midY)))
        }
    }

    /// The caret the menu is for, and what takes the menu away when a letter is typed, as UIKit's own goes.
    private var menuCaret: CGRect = .null
    private var menuGoes: [NSObjectProtocol] = []

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        menuGoes.forEach(NotificationCenter.default.removeObserver)
        menuGoes = []
    }

    /// Clear of the caret's line, above it or below.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        menuCaret
    }

    /// The text's own commands (Paste, Select, Select All), as UIKit's menu has them.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        UIMenu(children: suggestedActions)
    }
}
#endif
