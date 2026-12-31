#if os(macOS)
import SwiftUI
import AppKit
import HITListCore

/// A description's text view on the Mac (round 44, brief 232). Its bridge follows the title's (`HighlightTextField`): the owner's text
/// through `TextAgreement`, the keyboard moved by the owner's changes alone. What the keys mean is `NotesEditor`'s.
///
/// Until 1.0.2 the description was SwiftUI's field, an `NSTextField` underneath, whose Return ends the edit and selects everything:
/// George pressed it for a new line and "all it did was highlight the whole box".
struct NotesTextField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var look: NotesLook
    var maxLines: Int
    var isEditable: Bool
    var isFocused: Bool
    var formatter: NotesFormatter
    var foot: CGFloat
    var onFocusChange: (Bool) -> Void
    var onExit: (() -> Void)?
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = NotesNSTextView()
        view.delegate = context.coordinator
        view.coordinator = context.coordinator
        let scroll = NotesScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.focusRingType = .none
        scroll.documentView = view
        apply(to: view, context: context)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NotesNSTextView else { return }
        apply(to: view, context: context)
    }

    private func apply(to view: NotesNSTextView, context: Context) {
        let coordinator = context.coordinator
        view.apply(look: look, placeholder: placeholder)
        if view.isEditable != isEditable { view.isEditable = isEditable }
        if view.editor.formatter !== formatter { view.editor.formatter = formatter }
        view.openURL = { [openURL = context.environment.openURL] in openURL($0) }
        if !view.hasMarkedText() {
            switch coordinator.agreement.read(text, shown: coordinator.told) {
            case .inStep: break
            case .older: coordinator.settleNextTurn(view)
            case .owners: coordinator.takeOwnersText(text, into: view)
            }
        }
        // As the title's: only the owner's changes move the keyboard, not the field's own reports coming back.
        view.wantsFocus = isFocused
        guard isFocused != coordinator.lastFocus else { return }
        coordinator.lastFocus = isFocused
        guard !context.transaction[HighlightFocusReport.self] else { return }
        DispatchQueue.main.async { [isFocused] in
            guard view.wantsFocus == isFocused, let window = view.window, (window.firstResponder === view) != isFocused else { return }
            window.makeFirstResponder(isFocused ? view : nil)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? NotesNSTextView else { return nil }
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? max(scroll.bounds.width, 320)
        return CGSize(width: width, height: view.editor.stack.height(width: width, maxLines: maxLines, look: look))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NotesTextField
        var lastFocus = false
        /// What the field and its owner agree the text is, in the Markdown they speak.
        var agreement = TextAgreement()
        /// The Markdown of what the view shows, as last taken or told.
        private(set) var told = ""
        private var isSettling = false

        init(_ parent: NotesTextField) { self.parent = parent }

        func takeOwnersText(_ text: String, into view: NotesNSTextView) {
            view.editor.take(text)
            view.needsDisplay = true
            told = text
            agreement.agree(text)
        }

        func settleNextTurn(_ view: NotesNSTextView) {
            guard !isSettling else { return }
            isSettling = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.isSettling = false
                guard let view, !view.hasMarkedText() else { return }
                switch self.agreement.settle(owner: self.parent.text, shown: self.told) {
                case .nothing: break
                case .tellOwner: self.tell(view)
                case .takeOwners: self.takeOwnersText(self.parent.text, into: view)
                }
            }
        }

        /// The view's words, told to the owner as Markdown.
        func tell(_ view: NotesNSTextView) {
            told = view.editor.markdown
            guard parent.text != told else { return }
            agreement.tell(told)
            parent.text = told
        }

        /// Noted once the owner knows, not before: telling it draws first what was still to be drawn, with the owner's older word, and that
        /// was taken for its answer (round 45: the keyboard went again as it came).
        func focusChanged(_ focused: Bool, in view: NotesNSTextView) {
            parent.onFocusChange(focused)
            lastFocus = focused
            view.wantsFocus = focused
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NotesNSTextView, !view.isChangingItself else { return }
            view.editor.changed()
        }

        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            (textView as? NotesNSTextView)?.editor.allowed(new) ?? new
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? NotesNSTextView)?.editor.selectionChanged()
        }
    }
}

/// The text view under `NotesTextField`.
final class NotesNSTextView: NSTextView, NotesTextView, PointerText {
    let editor: NotesEditor
    weak var coordinator: NotesTextField.Coordinator?
    var openURL: (URL) -> Void = { _ in }
    var wantsFocus = false
    private(set) var isChangingItself = false
    private var placeholder = NSAttributedString()

    init() {
        editor = NotesEditor()
        super.init(frame: .zero, textContainer: editor.stack.container)
        editor.view = self
        isRichText = false
        importsGraphics = false
        // The steps are kept by `NotesHistory`; AppKit's own would only be in its way.
        allowsUndo = false
        usesFontPanel = false
        usesRuler = false
        drawsBackground = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainerInset = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        focusRingType = .none
        usesFindBar = false
        isAutomaticLinkDetectionEnabled = false
        smartInsertDeleteEnabled = true
        setAccessibilityLabel("Description")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(look: NotesLook, placeholder text: String) {
        // Never by `font`: that is the first letter's, and setting it takes the bold from all the others.
        if look != editor.look || insertionPointColor != look.tint {
            insertionPointColor = look.tint
            needsDisplay = true
        }
        editor.apply(look)
        let new = NSAttributedString(string: text, attributes: [.font: look.font, .foregroundColor: look.quietColor])
        if placeholder != new {
            placeholder = new
            setAccessibilityPlaceholderValue(text)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty { placeholder.draw(at: textContainerOrigin) }
    }

    // MARK: NotesTextView

    var selection: NSRange {
        get { selectedRange() }
        set { if selectedRange() != newValue { setSelectedRange(newValue) } }
    }

    var isComposing: Bool { hasMarkedText() }

    var isOffered: Bool {
        let offered = markedRange()
        return offered.length > 0 && selectedRange() == NSRange(location: offered.location, length: 0)
    }

    func dropOffer() {
        setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func editText(_ change: () -> Void) {
        isChangingItself = true
        change()
        // The spelling's marks, VoiceOver and the text's size hear of it.
        didChangeText()
        isChangingItself = false
    }

    func typeNext(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }

    /// AppKit tells nobody of a composition, and the owner did not know its letters: ⌘Return lost them. One that goes again (Esc, or a word
    /// the Mac only offered) leaves the text at rest, and an editor that has not heard of it is deaf to the caret: the next button changed the
    /// line it was in before (review 247).
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        editor.changed()
    }

    func editorDidChange(text: Bool) {
        if text {
            needsDisplay = true
            coordinator?.tell(self)
        }
        showCaretNextTurn()
    }

    // MARK: Keys

    /// ⌘B and the others, ⌘Return, ⌥⇧⌘V; a menu's or the card's same key comes after.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, isEditable, !hasMarkedText() || isOffered, event.modifierFlags.contains(.command),
           let key = NotesKey.pressed(event) {
            press(key)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌘Return where nothing took it for a key equivalent.
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), NotesKey.pressed(event) == .confirm {
            press(.confirm)
            return
        }
        super.keyDown(with: event)
    }

    private func press(_ key: NotesKey) {
        switch key {
        case .confirm: coordinator?.parent.onSubmit()
        case .pasteLetters: pasteAsPlainText(nil)
        default: editor.press(key)
        }
    }

    override func shouldChangeText(in range: NSRange, replacementString text: String?) -> Bool {
        guard super.shouldChangeText(in: range, replacementString: text) else { return false }
        guard let text, !isChangingItself else { return true }
        return editor.willChange(range, to: text)
    }

    override func doCommand(by selector: Selector) {
        // A key over a word that is only offered does what it does without it: Return took that word and made no line.
        if isOffered { dropOffer() }
        switch selector {
        // Return with any modifier is a line (⌥Return was the only one that was, until 1.0.2).
        case #selector(insertLineBreak(_:)), #selector(insertParagraphSeparator(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            insertNewline(nil)
        // A level in a list. Elsewhere as in the title (brief 94): on to the next control with Full Keyboard Access, else nothing.
        case #selector(insertTab(_:)), #selector(insertTabIgnoringFieldEditor(_:)):
            if !editor.tab(outward: false), NSApp.isFullKeyboardAccessEnabled { window?.selectNextKeyView(self) }
        case #selector(insertBacktab(_:)):
            if !editor.tab(outward: true), NSApp.isFullKeyboardAccessEnabled { window?.selectPreviousKeyView(self) }
        case #selector(deleteBackward(_:)):
            if !editor.backspace() { super.doCommand(by: selector) }
        default:
            super.doCommand(by: selector)
        }
    }

    /// Escape belongs to the card, as in the title; it is told directly (`NotesField.onExit`).
    override func cancelOperation(_ sender: Any?) {
        if let exit = coordinator?.parent.onExit {
            exit()
        } else {
            nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
        }
    }

    // MARK: Undo

    /// ⌘Z and the Edit menu: whole states (`NotesHistory`). Answered here as commands and not by naming the manager as this view's own:
    /// AppKit would write its steps into it too, `allowsUndo` or not.
    @objc func undo(_ sender: Any?) { editor.history.undoManager.undo() }
    @objc func redo(_ sender: Any?) { editor.history.undoManager.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): editor.history.undoManager.canUndo
        case #selector(redo(_:)): editor.history.undoManager.canRedo
        default: super.validateUserInterfaceItem(item)
        }
    }

    // MARK: Copy, paste and drop

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { NotesPasteboard.written }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { isEditable ? NotesPasteboard.readable : [] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        NotesPasteboard.write(editor.notes(in: selectedRange()), type: type, to: pasteboard)
    }

    /// A paste, and what is dropped here (the system has put the selection where it fell).
    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard isEditable, let notes = NotesPasteboard.read(pasteboard) else { return false }
        editor.insert(notes)
        return true
    }

    /// The description's own words dragged elsewhere in it. AppKit would put them there and then take as many letters away as they were;
    /// where a list's markers and numbers change with them, those would be other letters.
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable, sender.draggingSource as? NSTextView === self else { return super.performDragOperation(sender) }
        editor.move(selectedRange(), to: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)),
                    copies: !sender.draggingSourceOperationMask.contains(.move))
        return true
    }

    override func paste(_ sender: Any?) {
        guard isEditable, let notes = NotesPasteboard.read(.general) else { return }
        editor.insert(NotesPasteboard.holdsWords(.general) ? editor.spaced(notes) : notes)
    }

    override func copy(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        NotesPasteboard.write(editor.notes(in: selectedRange()), areWords: editor.isWholeWords(selectedRange()), to: .general)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        copy(sender)
        editor.cut()
    }

    /// The letters alone (⌥⇧⌘V).
    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable, let letters = NSPasteboard.general.string(forType: .string) else { return }
        editor.insertLetters(letters)
    }

    // MARK: The keyboard

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        PointerKeeper.stands(self)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsFocus, let window = self.window, window.firstResponder !== self else { return }
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            wantsFocus = true
            editor.isWriting = isEditable
            coordinator?.focusChanged(true, in: self)
            showCaretNextTurn()
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            wantsFocus = false
            // What was being composed stays as it stands; a word that was only offered goes.
            if isOffered { dropOffer() } else if hasMarkedText() { unmarkText() }
            // A selection nobody can type over any more would stand there grey.
            selection = NSRange(location: NSMaxRange(selectedRange()), length: 0)
            editor.isWriting = false
            coordinator?.focusChanged(false, in: self)
        }
        return resigned
    }

    private var isShowingCaret = false

    /// Keeps the caret's line in sight in the card that scrolls around the field, and the buttons under it, once the field has its new
    /// height: AppKit does so inside the field alone.
    private func showCaretNextTurn() {
        guard !isShowingCaret else { return }
        isShowingCaret = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isShowingCaret = false
            guard self.window?.firstResponder === self else { return }
            let page = self.enclosingScrollView?.superview?.enclosingScrollView?.documentView
            page?.layoutSubtreeIfNeeded()
            self.scrollRangeToVisible(self.selectedRange())
            guard let page else { return }
            var seen = page.convert(self.caretLine, from: self).insetBy(dx: 0, dy: -12)
            let more = max(0, (self.coordinator?.parent.foot ?? 0) - 12)
            seen.size.height += more
            if !page.isFlipped { seen.origin.y -= more }
            page.scrollToVisible(seen)
        }
    }

    /// The beginning of the caret's line, in this view: also of one that is out of sight, for which `firstRect` has no place (⌘↓ in a long
    /// description left the caret under the card's foot).
    private var caretLine: NSRect {
        guard let layoutManager, let textContainer, let length = textStorage?.length else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        let caret = NSMaxRange(selectedRange())
        let line = caret == length && (length == 0 || layoutManager.extraLineFragmentTextContainer != nil) ? layoutManager.extraLineFragmentRect
            : layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(caret, length - 1)), effectiveRange: nil)
        return NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y + line.minY, width: 1,
                      height: max(line.height, HighlightGeometry.lineHeight(of: editor.look.font)))
    }

    // MARK: Links and the pointer

    /// The address under `point` (this view's coordinates), while a click there opens it: when the text is not being written in, or with ⌘.
    func link(under point: NSPoint, command: Bool) -> URL? {
        guard command || !isEditable || window?.firstResponder !== self, textStorage?.length ?? 0 > 0,
              let layoutManager, let textContainer else { return nil }
        let place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(place) else { return nil }
        return editor.link(at: layoutManager.characterIndexForGlyph(at: glyph)).flatMap(NotesLink.url)
    }

    private func link(under event: NSEvent) -> URL? {
        link(under: convert(event.locationInWindow, from: nil), command: event.modifierFlags.contains(.command))
    }

    /// VoiceOver's way to them.
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        editor.links.compactMap { link in
            NotesLink.url(link.address).map { url in
                NSAccessibilityCustomAction(name: "Open “\(link.words)”") { [weak self] in
                    self?.openURL(url)
                    return self != nil
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let url = link(under: event) { return openURL(url) }
        super.mouseDown(with: event)
    }

    /// The hand over a link that a click would open (⌘ held makes it one while the text is written in), the I-beam over the words where they
    /// can be changed.
    func pointer(at point: NSPoint) -> NSCursor? {
        link(under: point, command: NSEvent.modifierFlags.contains(.command)) != nil ? .pointingHand : isEditable ? .iBeam : nil
    }

    /// As the title's.
    override func cursorUpdate(with event: NSEvent) { PointerKeeper.heard(event, over: self) }

    override func mouseMoved(with event: NSEvent) { PointerKeeper.heard(event, over: self) { super.mouseMoved(with: event) } }

    /// The system's menu without its fonts and text directions, which a description does not keep, and with the styles it does.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        for item in menu.items where item.submenu?.items.contains(where: { Self.strangers.contains($0.action) }) == true { menu.removeItem(item) }
        let index = layoutManager.flatMap { layout in
            textContainer.map { layout.characterIndex(for: convert(event.locationInWindow, from: nil), in: $0, fractionOfDistanceBetweenInsertionPoints: nil) }
        }
        if let address = index.flatMap(editor.link), let url = NotesLink.url(address) {
            menu.insertItem(NotesMenuItem("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
            }, at: 0)
            menu.insertItem(NotesMenuItem("Open Link") { [weak self] in self?.openURL(url) }, at: 0)
            menu.insertItem(.separator(), at: 2)
        }
        guard isEditable else { return menu }
        let format = NSMenu(title: "Format")
        let style = NotesEditing.style(at: selectedRange(), in: editor.notes), list = NotesEditing.list(at: selectedRange(), in: editor.notes)
        for key in [NotesKey.bold, .italic, .underline, .strikethrough, .bullets, .numbers] {
            if key == .bullets { format.addItem(.separator()) }
            let item = NotesMenuItem(key.shortcut.title) { [weak self] in self?.editor.press(key) }
            item.state = switch key {
            case .bold: style.contains(.bold) ? .on : .off
            case .italic: style.contains(.italic) ? .on : .off
            case .underline: style.contains(.underline) ? .on : .off
            case .strikethrough: style.contains(.strikethrough) ? .on : .off
            case .bullets: list == .bullet ? .on : .off
            default: list == .number ? .on : .off
            }
            format.addItem(item)
        }
        let item = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        item.submenu = format
        menu.addItem(item)
        return menu
    }

    private static let strangers: Set<Selector?> = [#selector(NSFontManager.orderFrontFontPanel(_:)), #selector(NSTextView.changeLayoutOrientation(_:)),
                                                    #selector(NSResponder.makeBaseWritingDirectionNatural(_:))]
}

/// A menu's line that runs a closure.
private final class NotesMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func chosen() { run() }
}

/// The description's scroll view: its text is always as wide as it and at least as tall, so a click anywhere in the field lands in the
/// text, and while everything fits the wheel is the card's.
final class NotesScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView else { return }
        let size = contentSize
        if view.frame.width != size.width { view.setFrameSize(NSSize(width: size.width, height: view.frame.height)) }
        if view.minSize.height != size.height {
            view.minSize = NSSize(width: 0, height: size.height)
            view.sizeToFit()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if let height = documentView?.frame.height, height <= contentSize.height + 0.5 {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
#endif
