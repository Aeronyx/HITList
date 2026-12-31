import Foundation
import Observation
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The text view of a description, as its editor needs it: the two platforms' own (`NotesUITextView`, `NotesNSTextView`).
@MainActor
protocol NotesTextView: AnyObject {
    /// UTF-16, as `NotesText` counts.
    var selection: NSRange { get set }
    /// An input method is composing: its letters are not the person's yet, and nothing may be changed under it.
    var isComposing: Bool { get }
    /// What is composed is only a word the keyboard offers, in gray after the caret: nobody has typed it.
    var isOffered: Bool { get }
    /// Takes that word away again.
    func dropOffer()
    /// Runs `change` on the text storage and tells the system's text input about it.
    func editText(_ change: () -> Void)
    func typeNext(_ attributes: [NSAttributedString.Key: Any])
    /// The words, their look or the caret changed: `text` is whether the first two may have.
    func editorDidChange(text: Bool)
}

/// What the formatting buttons show, and where they reach the description (round 44, brief 232). Held by the card and read by the box
/// (`NotesBox`: are they up?) and the buttons (what is on at the caret), so a caret that moves draws them again and not the card.
@MainActor
@Observable
final class NotesFormatter {
    /// The description has the keyboard and may be changed.
    private(set) var isWriting = false
    /// It will have it in a moment (`expect`).
    private(set) var isExpected = false
    private(set) var style: NotesStyle = []
    private(set) var list: NotesList?
    @ObservationIgnored weak var editor: NotesEditor?

    /// The buttons are there.
    var isUp: Bool { isWriting || isExpected }

    init() {}

    func show(isWriting: Bool, style: NotesStyle, list: NotesList?) {
        set(\.isWriting, isWriting)
        if isWriting { set(\.isExpected, false) }
        set(\.style, style)
        set(\.list, list)
    }

    /// Somebody asked for the description, and the keyboard is on its way to it: the buttons come with the box, in one motion, and not a
    /// third of a second later. Not for ever, if it never gets there.
    func expect() {
        guard !isWriting else { return }
        set(\.isExpected, true)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.set(\.isExpected, false)
        }
    }

    /// Told twice. A change is told before it is made, and where another transaction is still waiting (the keyboard's report, as a click
    /// goes into a bold word) SwiftUI draws at that very moment: buttons that come then read the old value and never heard of the new one.
    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<NotesFormatter, Value>, _ value: Value) {
        guard self[keyPath: path] != value else { return }
        self[keyPath: path] = value
        withMutation(keyPath: path) {}
    }
}

/// Writing in a description, the same on both platforms (round 44, brief 232): what the keys and buttons do comes from
/// `NotesEditing`, how it looks from `NotesLook`, Undo from `NotesHistory`; the text views hand their keys in here and show the result.
///
/// The words are always the text view's: `notes` reads them back out of it, and `markdown` is what the owner is told. That is written
/// over the text the owner gave (`original`), so a line nobody touched keeps its own bytes, and a letter typed and taken out again
/// leaves nothing to save.
@MainActor
final class NotesEditor {
    let stack = NotesTextStack()
    weak var view: (any NotesTextView)?
    var formatter: NotesFormatter? {
        didSet {
            formatter?.editor = self
            if formatter !== oldValue { showState() }
        }
    }
    private(set) var look = NotesLook.current(.card, typeSize: .large)
    /// The view has been given a look: an empty one's caret has no letter to take its height from.
    private var isDressed = false
    /// The view has the keyboard and may be written in.
    var isWriting = false { didSet { if isWriting != oldValue { writingChanged() } } }

    /// The owner's text the words were read from.
    private(set) var original = ""
    /// The words and the selection when they were last at rest: between two keys, with nothing being composed.
    private var settled = NotesHistory.State()
    private(set) lazy var history = NotesHistory(now: { [unowned self] in settled }, show: { [unowned self] in restore($0) })
    /// The style of the letter typed next: the caret's, or what a button chose there.
    private(set) var typing: NotesStyle = []

    /// A change the system is about to make, as it announced it.
    private struct Incoming {
        var range: NSRange
        var text: String
        var style: NotesStyle
        var link: String?
        /// What the letter means once it stands there ("- " a list, the second "*" bold).
        var meaning: NotesEdit?
    }

    private var incoming: Incoming?
    /// `willChange` let a change through that has not come yet.
    var isAnnounced: Bool { incoming != nil }
    /// The text is not as `settled` says: a change is under way here, or the system's has not come to `changed` yet.
    private var isMidChange = false
    /// The owner holds letters that were being composed, which may still be taken back.
    private var hasToldComposed = false
    private var read: NotesText?

    init() {
        stack.onLetters { [weak self] in
            self?.read = nil
            self?.isMidChange = true
        }
    }

    var notes: NotesText {
        if let read { return read }
        let now = stack.read()
        read = now
        return now
    }

    var markdown: String { notes.markdown(over: original) }

    // MARK: The owner's text and look

    /// The owner's text goes in: the caret to the end, and the history is let go, since it no longer describes this text.
    func take(_ markdown: String) {
        original = markdown
        let new = NotesText(markdown: markdown)
        put(new, selection: NSRange(location: new.text.utf16.count, length: 0))
        history.forget()
        typing = NotesEditing.style(at: settled.selection, in: new)
        ready()
    }

    func apply(_ look: NotesLook) {
        guard look != self.look || !isDressed else { return }
        self.look = look
        isDressed = true
        guard view?.isComposing != true else { return }
        stack.restyle(NSRange(location: 0, length: stack.storage.length), look: look, unknown: typing)
        ready()
    }

    private func restore(_ state: NotesHistory.State) {
        put(state.notes, selection: state.selection)
        typing = NotesEditing.style(at: state.selection, in: state.notes)
        ready()
        view?.editorDidChange(text: true)
    }

    /// Shows `new`, changing the letters only between the first and the last that differ, so the text does not jump.
    private func put(_ new: NotesText, selection: NSRange) {
        isMidChange = true
        view?.editText {
            let old = stack.storage.string as NSString, text = new.text as NSString
            let shorter = min(old.length, text.length)
            var head = 0, tail = 0
            while head < shorter, old.character(at: head) == text.character(at: head) { head += 1 }
            while tail < shorter - head, old.character(at: old.length - 1 - tail) == text.character(at: text.length - 1 - tail) { tail += 1 }
            // Never through the middle of a pair, which would leave half a letter for a moment.
            let gone = old.rangeOfComposedCharacterSequences(for: NSRange(location: head, length: old.length - tail - head))
            let come = NSRange(location: gone.location, length: gone.length + text.length - old.length)
            if gone.length > 0 || come.length > 0 {
                stack.replace(gone, with: NotesText(text: text.substring(with: come)))
            }
            let whole = NSRange(location: 0, length: stack.storage.length)
            stack.give([], link: nil, to: whole)
            for span in new.spans { stack.give(span.style, link: span.link, to: NSIntersectionRange(span.range, whole)) }
            stack.restyle(whole, look: look)
            let start = min(selection.location, whole.length)
            view?.selection = NSRange(location: start, length: min(selection.length, whole.length - start))
        }
        settle()
    }

    /// The text is at rest as it stands.
    private func settle() {
        read = nil
        incoming = nil
        isMidChange = false
        settled = NotesHistory.State(notes: notes, selection: view?.selection ?? NSRange(location: 0, length: 0))
    }

    private func ready() {
        typeNext()
        showState()
    }

    private func typeNext() {
        let caret = settled.selection.location
        view?.typeNext(look.attributes(typing, paragraph: stack.paragraph(at: caret, look: look)))
    }

    private func showState() {
        formatter?.show(isWriting: isWriting, style: typing, list: NotesEditing.list(at: settled.selection, in: settled.notes))
    }

    private func writingChanged() {
        history.breakStep()
        showState()
    }

    // MARK: What the system changes

    /// The system is about to put `text` in the place of `range`. False: not so, this has done what the key means instead.
    func willChange(_ range: NSRange, to text: String) -> Bool {
        incoming = nil
        if view?.isOffered == true, text == "\n" || text == "\r" || text == "\r\n" {
            // Return over a word that is only offered: a list goes on all the same.
            if isFree(), !returnKey() { insert(NotesText(text: "\n"), typing: typing.subtracting(.code)) }
            return false
        }
        guard let view, !view.isComposing else { return true }
        let selection = settled.selection
        if range == selection {
            if text == "\n" || text == "\r" || text == "\r\n" { return !returnKey() }
            // A tab is a level here and nothing else: no letter of a text.
            if text == "\t" { _ = tab(outward: false); return false }
        }
        // ⌥⌫ and ⌘⌫ at an item's first letter are Backspace there, not the last word of the line above.
        if text.isEmpty, selection.length == 0, NSMaxRange(range) == selection.location, backspace() { return false }
        var style = typing, link: String?
        if range.length > 0 {
            // Words the keyboard corrects, or a letter over a selection, look as what they replace.
            let first = notes.spans.first { NSLocationInRange(range.location, $0.range) }
            if range != selection { style = first?.style ?? [] }
            if let first, NSMaxRange(first.range) >= NSMaxRange(range) { link = first.link }
        } else {
            // A letter inside a link is the link's; at either end of it, it is not.
            link = notes.spans.first { $0.range.location < range.location && range.location < NSMaxRange($0.range) }?.link
        }
        let isLetter = text.count == 1 && range.length == 0 && range == selection
        // Where a list is cut into or put together, the rules do it: no marker is ever cut, and the numbers go on.
        if !isLetter, let edit = NotesEditing.replacing(range, with: letters(text, style: style, link: link), in: notes) {
            apply(edit, typing: text.isEmpty ? nil : style)
            return false
        }
        incoming = Incoming(range: range, text: text, style: style, link: link,
                            meaning: isLetter ? NotesEditing.typed(text, in: notes, selection: selection) : nil)
        return true
    }

    /// `text` in one style, which no line's end has.
    func letters(_ text: String, style: NotesStyle, link: String? = nil) -> NotesText {
        guard !style.isEmpty || link != nil else { return NotesText(text: text) }
        var spans: [NotesSpan] = [], at = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if !line.isEmpty { spans.append(NotesSpan(range: NSRange(location: at, length: line.utf16.count), style: style, link: link)) }
            at += line.utf16.count + 1
        }
        return NotesText(text: text, spans: spans)
    }

    /// The system changed the text: the new letters get their look, a letter that means something does it, and the owner is told.
    func changed() {
        guard let view else { return }
        guard !view.isComposing else {
            // Told all the same, as the letters stand: a card closed now asks about them.
            if !view.isOffered {
                hasToldComposed = true
                view.editorDidChange(text: true)
            }
            return
        }
        let before = settled, incoming = incoming
        var edited = NSRange(location: view.selection.location, length: 0), kind = NotesHistory.Kind.step
        if let incoming {
            let new = NSRange(location: incoming.range.location, length: incoming.text.utf16.count)
            edited = new
            if NSMaxRange(new) <= stack.storage.length, (stack.storage.string as NSString).substring(with: new) == incoming.text {
                if new.length > 0 { stack.give(incoming.style, link: incoming.link, to: new) }
            } else {
                edited = NSRange(location: 0, length: stack.storage.length)
            }
            kind = self.kind(incoming, before: before)
        } else {
            // It came without a word (an input method, a system panel): the whole text is looked over.
            edited = NSRange(location: 0, length: stack.storage.length)
        }
        stack.restyle(edited, look: look, unknown: typing)
        read = nil
        findAddresses(in: edited)
        read = nil
        let selection = view.selection
        let allowed = NotesEditing.clamped(selection, in: notes, from: nil)
        if allowed != selection { view.selection = allowed }
        settle()
        defer { hasToldComposed = false }
        guard settled.notes != before.notes else {
            ready()
            // Composed and given up again: the owner goes back too.
            if hasToldComposed { view.editorDidChange(text: true) }
            return
        }
        history.changed(from: before, kind)
        if let incoming, let meaning = incoming.meaning {
            // The letter was a step of its own: Undo gives it back, and it stays a letter.
            apply(NotesEditing.afterTyping(incoming.text, in: before.notes, selection: before.selection, meaning),
                  typing: meaning.typing ?? incoming.style)
            return
        }
        if incoming == nil || incoming?.text.isEmpty == true { typing = NotesEditing.style(at: settled.selection, in: settled.notes) }
        if incoming?.text == "\n" { typing.remove(.code) }
        ready()
        view.editorDidChange(text: true)
    }

    private func kind(_ incoming: Incoming, before: NotesHistory.State) -> NotesHistory.Kind {
        let isOneLetter = incoming.text.count == 1 && incoming.range == before.selection
        if isOneLetter, incoming.range.length == 0 {
            return .typing(from: incoming.range.location, at: incoming.range.location + incoming.text.utf16.count)
        }
        if incoming.text.isEmpty, before.selection.length == 0 { return .deleting(from: NSMaxRange(incoming.range), at: incoming.range.location) }
        // Letters over a selection begin a step, and the next ones go on with it.
        return isOneLetter ? .typing(from: -1, at: incoming.range.location + incoming.text.utf16.count) : .step
    }

    /// The caret or the selection went elsewhere without a letter changing.
    func selectionChanged() {
        guard let view, !isMidChange, !view.isComposing, view.selection != settled.selection else { return }
        guard incoming == nil else {
            // A change was announced and the selection moves before the letters do: that is part of it. Or it was never made: then nothing has
            // taken it up a turn later.
            DispatchQueue.main.async { [weak self] in
                self?.incoming = nil
                self?.selectionChanged()
            }
            return
        }
        history.breakStep()
        settled.selection = view.selection
        typing = NotesEditing.style(at: settled.selection, in: settled.notes)
        ready()
        view.editorDidChange(text: false)
    }

    /// Where the selection may go: never inside a marker.
    func allowed(_ selection: NSRange) -> NSRange {
        guard !isMidChange, view?.isComposing != true else { return selection }
        return NotesEditing.clamped(selection, in: settled.notes, from: settled.selection)
    }

    // MARK: Keys and buttons

    /// Nothing is being composed, so the words may be changed. A word that is only offered goes first: it stands among them and is nobody's.
    func isFree() -> Bool {
        if view?.isOffered == true { view?.dropOffer() }
        return view?.isComposing == false
    }

    /// One change of ours: a step to undo.
    func apply(_ edit: NotesEdit, typing next: NotesStyle? = nil) {
        guard let view, !edit.changesNothing else { return }
        let before = settled
        isMidChange = true
        view.editText {
            stack.replace(edit.range, with: edit.replacement)
            stack.restyle(NSRange(location: edit.range.location, length: edit.replacement.text.utf16.count), look: look)
            view.selection = edit.selection
        }
        settle()
        history.changed(from: before, .step)
        typing = next ?? edit.typing ?? NotesEditing.style(at: settled.selection, in: settled.notes)
        ready()
        view.editorDidChange(text: true)
    }

    /// Return. True when it did something other than a plain new line.
    private func returnKey() -> Bool {
        guard let edit = NotesEditing.returnKey(in: notes, selection: settled.selection) else {
            history.breakStep()
            return false
        }
        // Bold goes on in the next line, as it does in any editor; code and a link end with theirs.
        apply(edit, typing: typing.subtracting(.code))
        return true
    }

    /// Tab and Shift-Tab. False outside a list, where they mean nothing here.
    func tab(outward: Bool) -> Bool {
        guard isFree(), NotesEditing.list(at: settled.selection, in: settled.notes) != nil else { return false }
        if let edit = NotesEditing.tab(in: settled.notes, selection: settled.selection, outward: outward) { apply(edit, typing: typing) }
        return true
    }

    func toggle(_ style: NotesStyle) {
        guard isWriting, isFree() else { return }
        if let edit = NotesEditing.toggle(style, in: settled.notes, selection: settled.selection) {
            apply(edit)
        } else {
            // What is typed in it is a step of its own.
            history.breakStep()
            typing.formSymmetricDifference(style)
            ready()
        }
    }

    func toggle(_ list: NotesList) {
        guard isWriting, isFree(),
              let edit = NotesEditing.toggle(list, in: settled.notes, selection: settled.selection) else { return }
        apply(edit, typing: typing)
    }

    /// What a key of `NotesKey` does to the words; the text view does the two that need it.
    func press(_ key: NotesKey) {
        switch key {
        case .bold: toggle(.bold)
        case .italic: toggle(.italic)
        case .underline: toggle(.underline)
        case .strikethrough: toggle(.strikethrough)
        case .bullets: toggle(.bullet)
        case .numbers: toggle(.number)
        case .indent: _ = tab(outward: false)
        case .outdent: _ = tab(outward: true)
        case .confirm, .pasteLetters: break
        }
    }

    /// Backspace. True when it moved an item out or took its marker away.
    func backspace() -> Bool {
        guard isFree(), settled.selection.length == 0,
              let edit = NotesEditing.backspace(in: settled.notes, selection: settled.selection) else { return false }
        apply(edit, typing: typing)
        return true
    }

    // MARK: Links

    /// The links and what they say, for whoever can't click one: VoiceOver's actions.
    var links: [(words: String, address: String)] {
        let text = notes.text as NSString
        return notes.spans.compactMap { span in span.link.map { (text.substring(with: span.range), $0) } }
    }

    /// The address of the link at `offset`.
    func link(at offset: Int) -> String? {
        guard offset >= 0, offset < stack.storage.length else { return nil }
        return stack.storage.attribute(NotesLook.linkKey, at: offset, effectiveRange: nil) as? String
    }

    /// An address typed or changed in the lines of `edited` is a link as it stands, as it will be when it is read again. Words with an
    /// address behind them keep that one.
    private func findAddresses(in edited: NSRange) {
        for line in stack.lines(in: edited) where line.words.length > 0 {
            let words = (stack.storage.string as NSString).substring(with: line.words)
            guard words.contains("://") else { continue }
            // Links that were nothing but their address before this change: they go with their letters.
            let before = settled.notes.text as NSString
            let bare = Set(settled.notes.spans.compactMap { span in span.link.flatMap { before.substring(with: span.range) == $0 ? $0 : nil } })
            var links: [(range: NSRange, address: String)] = []
            stack.storage.enumerateAttribute(NotesLook.linkKey, in: line.words) { link, range, _ in
                if let link = link as? String, bare.contains(link) { links.append((range, link)) }
            }
            // The line as it would be stored without them, read again.
            let spans = notes.spans.filter { NSLocationInRange($0.range.location, line.words) }.map { span in
                NotesSpan(range: NSRange(location: span.range.location - line.words.location, length: span.range.length), style: span.style,
                          link: span.link.flatMap { bare.contains($0) ? nil : $0 })
            }.filter { !$0.style.isEmpty || $0.link != nil }
            let read = NotesText(markdown: NotesText(text: words, spans: spans).markdown(over: ""))
            guard read.text == words else { continue }
            let found = read.spans.compactMap { span -> (range: NSRange, address: String)? in
                guard let link = span.link, (words as NSString).substring(with: span.range) == link else { return nil }
                return (NSRange(location: line.words.location + span.range.location, length: span.range.length), link)
            }
            guard !links.elementsEqual(found, by: { $0.range == $1.range && $0.address == $1.address }) else { continue }
            for link in links { stack.storage.removeAttribute(NotesLook.linkKey, range: link.range) }
            for link in found { stack.storage.addAttribute(NotesLook.linkKey, value: link.address, range: link.range) }
            stack.restyle(line.range, look: look, unknown: typing)
        }
    }
}
