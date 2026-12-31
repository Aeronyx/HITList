#if os(iOS)
import SwiftUI
import UIKit
import HITListCore

/// A description's text view on iPhone and iPad (round 44, brief 232). Its bridge follows the title's (`HighlightTextField`): the
/// owner's text through `TextAgreement`, the keyboard moved by the owner's changes alone and told by reports. What the keys mean is
/// `NotesEditor`'s.
struct NotesTextField: UIViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var look: NotesLook
    var maxLines: Int
    var isEditable: Bool
    var isFocused: Bool
    var formatter: NotesFormatter
    var foot: CGFloat
    var onFocusChange: (Bool) -> Void
    /// The Mac's Esc.
    var onExit: (() -> Void)?
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> NotesUITextView {
        let view = NotesUITextView()
        view.delegate = context.coordinator
        view.coordinator = context.coordinator
        apply(to: view, context: context)
        return view
    }

    func updateUIView(_ view: NotesUITextView, context: Context) {
        context.coordinator.parent = self
        apply(to: view, context: context)
    }

    private func apply(to view: NotesUITextView, context: Context) {
        let coordinator = context.coordinator
        view.apply(look: look, placeholder: placeholder)
        view.foot = foot
        if view.isEditable != isEditable { view.isEditable = isEditable }
        if view.editor.formatter !== formatter { view.editor.formatter = formatter }
        view.openURL = { [openURL = context.environment.openURL] in openURL($0) }
        if view.markedTextRange == nil {
            switch coordinator.agreement.read(text, shown: coordinator.told) {
            case .inStep: break
            case .older: coordinator.settleNextTurn(view)
            case .owners: coordinator.takeOwnersText(text, into: view)
            }
        }
        // As the title's: only the owner's changes move the keyboard, "let go" at once, "take it" a turn later.
        let isReport = context.transaction[HighlightFocusReport.self]
        if coordinator.reported == isFocused { coordinator.reported = nil }
        if isFocused != coordinator.lastFocus,
           !HighlightTextField.Coordinator.isStale(isFocused, isReport: isReport, reported: coordinator.reported,
                                                   since: Date.now.timeIntervalSince(coordinator.reportedAt)) {
            coordinator.lastFocus = isFocused
            if !isReport {
                view.wantsFocus = isFocused
                if isFocused {
                    DispatchQueue.main.async { view.takeKeyboardForOwner() }
                } else {
                    view.giveUpKeyboardForOwner()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: NotesUITextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? max(view.bounds.width, 320)
        return CGSize(width: width, height: view.editor.stack.height(width: width, maxLines: maxLines, look: look))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NotesTextField
        var lastFocus = false
        /// The title's books of its own reports (`HighlightTextField.Coordinator.reported`).
        var reported: Bool?
        var reportedAt = Date.distantPast
        /// What the field and its owner agree the text is, in the Markdown they speak.
        var agreement = TextAgreement()
        /// The Markdown of what the view shows, as last taken or told.
        private(set) var told = ""
        private var isSettling = false

        init(_ parent: NotesTextField) { self.parent = parent }

        func takeOwnersText(_ text: String, into view: NotesUITextView) {
            view.editor.take(text)
            view.updatePlaceholder()
            view.invalidateIntrinsicContentSize()
            told = text
            agreement.agree(text)
        }

        func settleNextTurn(_ view: NotesUITextView) {
            guard !isSettling else { return }
            isSettling = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.isSettling = false
                guard let view, view.markedTextRange == nil else { return }
                switch self.agreement.settle(owner: self.parent.text, shown: self.told) {
                case .nothing: break
                case .tellOwner: self.tell(view)
                case .takeOwners: self.takeOwnersText(self.parent.text, into: view)
                }
            }
        }

        /// The view's words, told to the owner as Markdown.
        func tell(_ view: NotesUITextView) {
            told = view.editor.markdown
            guard parent.text != told else { return }
            agreement.tell(told)
            parent.text = told
        }

        private func report(_ focused: Bool) {
            reported = focused
            reportedAt = .now
            parent.onFocusChange(focused)
        }

        func textViewDidChange(_ textView: UITextView) { (textView as? NotesUITextView)?.editor.changed() }

        func textViewDidChangeSelection(_ textView: UITextView) { (textView as? NotesUITextView)?.selectionMoved() }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            (textView as? NotesUITextView)?.editor.willChange(range, to: text) ?? true
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            guard let view = textView as? NotesUITextView else { return }
            view.wantsFocus = true
            lastFocus = true
            view.editor.isWriting = view.isEditable
            if !view.isMovingKeyboardForOwner { report(true) }
            // The line that was tapped may stand where the buttons come.
            view.showCaretNextTurn(animated: true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard let view = textView as? NotesUITextView else { return }
            // What was being composed stays as it stands (the next letter would take its place); a word that was only offered goes.
            if view.isOffered { view.dropOffer() } else if view.isComposing { view.unmarkText() }
            view.wantsFocus = false
            lastFocus = false
            view.editor.isWriting = false
            // As the title's (brief 220): the owner's word is stale until it has heard.
            if !view.isMovingKeyboardForOwner, parent.isFocused {
                reported = false
                reportedAt = .now
            }
            guard !view.isMovingKeyboardForOwner else { return }
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, !view.wantsFocus, !view.isFirstResponder else { return }
                self.report(false)
            }
        }

        /// The four styles for a selection, and what can be done with a link.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let view = textView as? NotesUITextView else { return nil }
            return UIMenu(children: view.linkActions(at: range) + view.withStyles(suggestedActions, for: range))
        }
    }
}

extension UITextView {
    /// What is composed is only a word the keyboard offers, in gray after the caret: nobody has typed it, and `text` holds it all the same.
    var isOffered: Bool {
        guard let offered = markedTextRange, let caret = selectedTextRange else { return false }
        return !offered.isEmpty && caret.isEmpty && compare(caret.start, to: offered.start) == .orderedSame
    }
}

/// The text view under `NotesTextField`.
final class NotesUITextView: UITextView, NotesTextView {
    let editor: NotesEditor
    weak var coordinator: NotesTextField.Coordinator?
    var openURL: (URL) -> Void = { _ in }
    /// `NotesField.foot`.
    var foot: CGFloat = 0
    var wantsFocus = false
    private(set) var isMovingKeyboardForOwner = false
    private let placeholderLabel = UILabel()
    private lazy var linkTap = UITapGestureRecognizer(target: self, action: #selector(tapLink(_:)))
    private let linkTapDelegate = LinkTapDelegate()

    init() {
        editor = NotesEditor()
        super.init(frame: .zero, textContainer: editor.stack.container)
        editor.view = self
        backgroundColor = .clear
        textContainerInset = .zero
        isScrollEnabled = true
        showsVerticalScrollIndicator = true
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = false
        dataDetectorTypes = []
        keyboardAppearance = .dark
        autocapitalizationType = .sentences
        adjustsFontForContentSizeCategory = false
        // Its own styles, not the system's: those bring fonts and colours the app does not have.
        allowsEditingTextAttributes = false
        // UIKit moves dragged words by counting letters, which is wrong where a list's markers and numbers change with them.
        textDragInteraction?.isEnabled = false
        accessibilityLabel = "Description"
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        placeholderLabel.isAccessibilityElement = false
        addSubview(placeholderLabel)
        linkTapDelegate.view = self
        linkTap.delegate = linkTapDelegate
        addGestureRecognizer(linkTap)
        // The card has made room for the keyboard only now, and the line tapped may lie under its foot.
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown), name: UIResponder.keyboardDidShowNotification, object: nil)
        // The system's own steps, which nobody asks for (`undoManager`), need not be kept.
        super.undoManager?.disableUndoRegistration()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Undo by a shake, three fingers, ⌘Z and the iPad's bar: whole states (`NotesHistory`).
    override var undoManager: UndoManager? { editor.history.undoManager }

    func apply(look: NotesLook, placeholder: String) {
        // Never by `font`: that is the first letter's, and setting it takes the bold from all the others.
        if look != editor.look || placeholderLabel.font != look.font {
            tintColor = look.tint
            placeholderLabel.font = look.font
            placeholderLabel.textColor = look.quietColor
        }
        editor.apply(look)
        if placeholderLabel.text != placeholder { placeholderLabel.text = placeholder }
    }

    func updatePlaceholder() { placeholderLabel.isHidden = textStorage.length > 0 }

    // MARK: NotesTextView

    var selection: NSRange {
        get { selectedRange }
        set { if selectedRange != newValue { selectedRange = newValue } }
    }

    var isComposing: Bool { markedTextRange != nil }

    func dropOffer() { setMarkedText("", selectedRange: NSRange(location: 0, length: 0)) }

    /// UIKit says nothing when the last composed letter is taken back: the owner went on holding it, and the editor was deaf to the caret
    /// (review 247).
    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        super.setMarkedText(markedText, selectedRange: selectedRange)
        if !isComposing { editor.changed() }
    }

    override func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        super.setAttributedMarkedText(markedText, selectedRange: selectedRange)
        if !isComposing { editor.changed() }
    }

    func editText(_ change: () -> Void) {
        inputDelegate?.textWillChange(self)
        change()
        inputDelegate?.textDidChange(self)
    }

    func typeNext(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }

    func editorDidChange(text: Bool) {
        if text {
            updatePlaceholder()
            coordinator?.tell(self)
            invalidateIntrinsicContentSize()
        }
        showCaretNextTurn()
    }

    /// The caret or the selection moved: out of a marker, if it went into one.
    func selectionMoved() {
        let allowed = editor.allowed(selectedRange)
        if allowed != selectedRange { selectedRange = allowed }
        editor.selectionChanged()
    }

    // MARK: Keys

    /// The keyboard asks the delegate before each letter; what types without one (a test, an assistive device's own call) does not.
    override func insertText(_ text: String) {
        if editor.isAnnounced || editor.willChange(selectedRange, to: text) { super.insertText(text) }
    }

    override func deleteBackward() {
        if !editor.backspace() { super.deleteBackward() }
    }

    /// ⌘B, ⌘I and ⌘U are the system's names for these.
    override func toggleBoldface(_ sender: Any?) { editor.toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { editor.toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { editor.toggle(.underline) }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)):
            isEditable && isFirstResponder
        case #selector(pasteAndMatchStyle(_:)):
            isEditable && isFirstResponder && UIPasteboard.general.hasStrings
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        guard isEditable else { return super.keyCommands }
        // ⌥⇧⌘V is the system's own: read by a command of ours, the pasteboard asks the person each time.
        let commands = NotesKey.allCases.filter { $0 != .pasteLetters }.map { key in
            let command = UIKeyCommand(title: key.shortcut.title, action: #selector(pressed(_:)), input: key.input, modifierFlags: key.modifiers,
                                       propertyList: key.rawValue)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + commands
    }

    @objc private func pressed(_ command: UIKeyCommand) {
        guard let key = (command.propertyList as? String).flatMap(NotesKey.init) else { return }
        if key == .confirm { coordinator?.parent.onSubmit() } else { editor.press(key) }
    }

    // MARK: Copy and paste

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        NotesPasteboard.write(editor.notes(in: selectedRange), areWords: editor.isWholeWords(selectedRange))
    }

    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange.length > 0 else { return }
        copy(sender)
        editor.cut()
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        guard let notes = NotesPasteboard.read() else { return super.paste(sender) }
        editor.insert(NotesPasteboard.holdsWords() ? editor.spaced(notes) : notes)
    }

    /// The letters alone (⌥⇧⌘V).
    override func pasteAndMatchStyle(_ sender: Any?) {
        guard isEditable, let letters = UIPasteboard.general.string else { return }
        editor.insertLetters(letters)
    }

    // MARK: The edit menu

    /// The system's menus with the fourth style in its Format, after Underline; or with a Format of ours where it offers none.
    func withStyles(_ elements: [UIMenuElement], for range: NSRange) -> [UIMenuElement] {
        guard isEditable, range.length > 0 else { return elements }
        let now = NotesEditing.style(at: range, in: editor.notes)
        func action(_ key: NotesKey, _ symbol: String, _ style: NotesStyle) -> UIAction {
            UIAction(title: key.shortcut.title, image: UIImage(systemName: symbol), state: now.contains(style) ? .on : .off) { [weak self] _ in
                self?.editor.press(key)
            }
        }
        let fourth = action(.strikethrough, "strikethrough", .strikethrough)
        var isIn = false
        func added(_ element: UIMenuElement) -> UIMenuElement {
            guard let menu = element as? UIMenu else { return element }
            var children = menu.children.map(added)
            if let last = children.lastIndex(where: { ($0 as? UICommand)?.action == #selector(toggleUnderline(_:)) }) {
                children.insert(fourth, at: last + 1)
                isIn = true
            }
            return menu.replacingChildren(children)
        }
        let all = elements.map(added)
        if isIn { return all }
        return elements + [UIMenu(title: "Format", image: UIImage(systemName: "bold.italic.underline"), children: [
            action(.bold, "bold", .bold), action(.italic, "italic", .italic), action(.underline, "underline", .underline), fourth,
        ])]
    }

    /// Ticks the system's own three.
    override func validate(_ command: UICommand) {
        super.validate(command)
        let style: NotesStyle = switch command.action {
        case #selector(toggleBoldface(_:)): .bold
        case #selector(toggleItalics(_:)): .italic
        case #selector(toggleUnderline(_:)): .underline
        default: []
        }
        if !style.isEmpty { command.state = editor.typing.contains(style) ? .on : .off }
    }

    func linkActions(at range: NSRange) -> [UIMenuElement] {
        guard let address = editor.link(at: range.location) ?? (range.location > 0 && range.length == 0 ? editor.link(at: range.location - 1) : nil),
              let url = NotesLink.url(address) else { return [] }
        return [UIAction(title: "Open Link") { [weak self] _ in self?.openURL(url) },
                UIAction(title: "Copy Link") { _ in UIPasteboard.general.string = address }]
    }

    // MARK: Links

    /// The address under `point` (this view's coordinates), while a tap there opens it: not while the text is being written in, when a
    /// tap puts the caret (Open Link is in its menu then).
    func link(under point: CGPoint) -> URL? {
        guard !isFirstResponder || !isEditable, textStorage.length > 0 else { return nil }
        let place = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        // `glyphIndex` names the nearest letter: the finger has to be on it, give or take.
        let letter = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard letter.insetBy(dx: -6, dy: -4).contains(place) else { return nil }
        return editor.link(at: layoutManager.characterIndexForGlyph(at: glyph)).flatMap(NotesLink.url)
    }

    /// VoiceOver's double tap writes in the text; its links are actions of it.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            editor.links.compactMap { link in
                NotesLink.url(link.address).map { url in
                    UIAccessibilityCustomAction(name: "Open “\(link.words)”") { [weak self] _ in
                        self?.openURL(url)
                        return self != nil
                    }
                }
            }
        }
        set {}
    }

    @objc private func tapLink(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let url = link(under: recognizer.location(in: self)) else { return }
        openURL(url)
    }

    /// As the title's boxes: the link's tap goes first where there is a link, and takes no other touch.
    private final class LinkTapDelegate: NSObject, UIGestureRecognizerDelegate {
        weak var view: NotesUITextView?

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view else { return false }
            return view.link(under: touch.location(in: view)) != nil
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let view, other !== recognizer, let otherView = other.view else { return false }
            return other is UITapGestureRecognizer && (otherView === view || otherView.isDescendant(of: view))
        }
    }

    // MARK: The keyboard

    func takeKeyboardForOwner() {
        guard wantsFocus, window != nil, !isFirstResponder else { return }
        isMovingKeyboardForOwner = true
        becomeFirstResponder()
        isMovingKeyboardForOwner = false
    }

    func giveUpKeyboardForOwner() {
        guard isFirstResponder else { return }
        isMovingKeyboardForOwner = true
        resignFirstResponder()
        isMovingKeyboardForOwner = false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.takeKeyboardForOwner() }
    }

    // MARK: Place

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = placeholderLabel.sizeThatFits(bounds.size)
        placeholderLabel.frame = CGRect(x: 0, y: 0, width: min(size.width, bounds.width), height: size.height)
        // Text that fits needs no scrolling: a line typed before SwiftUI grows the field must not leave it scrolled up.
        if contentSize.height <= bounds.height + 0.5, contentOffset.y != 0 { contentOffset = .zero }
    }

    /// The caret as tall as its letters, not as the space under them too.
    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        rect.size.height = min(rect.height, editor.look.font.lineHeight)
        return rect
    }

    private var isShowingCaret = false

    /// Keeps the caret's line in sight in the card that scrolls around the field, and the buttons under it, once the field has its new
    /// height: UIKit does so inside the text view alone, and the card's foot stands over whatever is lower.
    func showCaretNextTurn(animated: Bool = false) {
        guard !isShowingCaret else { return }
        isShowingCaret = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isShowingCaret = false
            self.showCaret(animated: animated)
        }
    }

    @objc private func keyboardShown() { showCaret(animated: true) }

    private func showCaret(animated: Bool = false) {
        guard isFirstResponder, let end = selectedTextRange?.end else { return }
        let page = sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UIScrollView }.first
        page?.layoutIfNeeded()
        scrollRangeToVisible(selectedRange)
        guard let page else { return }
        let caret = caretRect(for: end).intersection(bounds)
        guard !caret.isNull, !caret.isInfinite else { return }
        let seen = CGRect(x: caret.minX, y: caret.minY - 12, width: caret.width, height: caret.height + 12 + max(12, foot))
        page.scrollRectToVisible(page.convert(seen, from: self), animated: animated)
    }
}
#endif
