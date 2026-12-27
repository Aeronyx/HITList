import SwiftUI

/// One line of the quick-add card's sub-task list: a plain, borderless text field in Inter that tells its
/// owner about Return and about Backspace on an empty line. A SwiftUI `TextField` can do neither on the
/// iPhone's on-screen keyboard (`onKeyPress` sees hardware keys only) nor reliably on the Mac (the field
/// editor eats Delete), so this is a `UITextField` / `NSTextField` underneath.
///
/// Focus is the owner's: `isFocused` asks for it, `onFocus` reports the field took it (a tap), `onBlur` that it went to
/// another field by itself. Only a change of `isFocused` asks (brief 220): asked again at every update, a line took the
/// keyboard back from the description at the next key typed there.
struct SubtaskLineField: View {
    let placeholder: String
    @Binding var text: String
    var isFocused: Bool
    var onFocus: () -> Void = {}
    var onBlur: () -> Void = {}
    var onReturn: () -> Void
    var onDeleteEmpty: () -> Void
    /// The type's size, and whether it grows with the text size (the editor's list does; quick add's lines do not).
    var size: CGFloat = SubtaskLineField.fontSize
    var scales = false
    /// Nil: as tall as its type.
    var height: CGFloat? = SubtaskLineField.height

    #if os(macOS)
    static let fontSize: CGFloat = 13
    static let height: CGFloat = 22
    #else
    static let fontSize: CGFloat = 16
    static let height: CGFloat = 30
    #endif

    var body: some View {
        LineFieldRepresentable(placeholder: placeholder, text: $text, isFocused: isFocused, onFocus: onFocus,
                               onBlur: onBlur, onReturn: onReturn, onDeleteEmpty: onDeleteEmpty, size: size, scales: scales,
                               textColor: HITColor.text, placeholderColor: Theme.secondaryText, tint: Theme.accent)
            .frame(height: height)
            .frame(maxWidth: .infinity)
    }
}

#if os(iOS)
import UIKit

private final class BackspaceTextField: UITextField {
    var onDeleteEmpty: () -> Void = {}
    /// The owner asked for the cursor; honoured as soon as the field is in a window (a line just
    /// revealed is updated before it is).
    var wantsFocus = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if wantsFocus, window != nil, !isFirstResponder { becomeFirstResponder() }
    }

    override func deleteBackward() {
        if (text ?? "").isEmpty { onDeleteEmpty() } else { super.deleteBackward() }
    }
}

private struct LineFieldRepresentable: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let isFocused: Bool
    let onFocus: () -> Void
    let onBlur: () -> Void
    let onReturn: () -> Void
    let onDeleteEmpty: () -> Void
    let size: CGFloat
    let scales: Bool
    let textColor: Color
    let placeholderColor: Color
    let tint: Color

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private func font(for typeSize: DynamicTypeSize) -> UIFont {
        let base = UIFont(name: HITFont.postScriptName(.regular), size: size) ?? .systemFont(ofSize: size)
        guard scales else { return base }
        return UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize)))
    }

    func makeUIView(context: Context) -> BackspaceTextField {
        let field = BackspaceTextField()
        field.delegate = context.coordinator
        field.borderStyle = .none
        field.returnKeyType = .next
        field.autocapitalizationType = .sentences
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: BackspaceTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        let font = font(for: context.environment.dynamicTypeSize)
        if field.font != font { field.font = font }
        field.textColor = UIColor(textColor)
        field.tintColor = UIColor(tint)
        field.attributedPlaceholder = NSAttributedString(string: placeholder,
                                                         attributes: [.foregroundColor: UIColor(placeholderColor)])
        field.onDeleteEmpty = { context.coordinator.parent.onDeleteEmpty() }
        guard context.coordinator.asked != isFocused else { return }
        context.coordinator.asked = isFocused
        field.wantsFocus = isFocused
        if isFocused, !field.isFirstResponder {
            // After this update: a field just inserted is not in a window yet (`didMoveToWindow` then takes it). Not if
            // the owner has changed its mind by then.
            DispatchQueue.main.async {
                if field.wantsFocus, field.window != nil, !field.isFirstResponder { field.becomeFirstResponder() }
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LineFieldRepresentable
        /// The owner's `isFocused` as last seen, so only a change of it moves the keyboard.
        var asked = false
        init(_ parent: LineFieldRepresentable) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            (textField as? BackspaceTextField)?.wantsFocus = true
            parent.onFocus()
        }

        /// Told a turn later, and not if the keyboard is back by then: the owner may be moving it itself.
        func textFieldDidEndEditing(_ textField: UITextField) {
            (textField as? BackspaceTextField)?.wantsFocus = false
            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, textField?.isFirstResponder != true else { return }
                self.parent.onBlur()
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onReturn()
            return false
        }
    }
}

#else
import AppKit

private struct LineFieldRepresentable: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let isFocused: Bool
    let onFocus: () -> Void
    let onBlur: () -> Void
    let onReturn: () -> Void
    let onDeleteEmpty: () -> Void
    let size: CGFloat
    let scales: Bool
    let textColor: Color
    let placeholderColor: Color
    let tint: Color

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusReportingTextField()
        field.delegate = context.coordinator
        field.onFocus = { context.coordinator.parent.onFocus() }
        field.font = NSFont(name: HITFont.postScriptName(.regular), size: size)
            ?? .systemFont(ofSize: size)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.textColor = NSColor(textColor)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(placeholderColor),
            .font: field.font ?? NSFont.systemFont(ofSize: size),
        ])
        (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(tint)
        guard context.coordinator.asked != isFocused else { return }
        context.coordinator.asked = isFocused
        if isFocused, field.currentEditor() == nil {
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                guard coordinator?.asked == true, let window = field.window, field.currentEditor() == nil else { return }
                window.makeFirstResponder(field)
                (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(tint)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LineFieldRepresentable
        /// The owner's `isFocused` as last seen, so only a change of it moves the keyboard.
        var asked = false
        init(_ parent: LineFieldRepresentable) { self.parent = parent }

        func controlTextDidEndEditing(_ obj: Notification) {
            let field = obj.object as? NSTextField
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, field?.currentEditor() == nil else { return }
                self.parent.onBlur()
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onReturn()
                return true
            case #selector(NSResponder.deleteBackward(_:)) where textView.string.isEmpty:
                parent.onDeleteEmpty()
                return true
            default:
                return false
            }
        }
    }
}

/// Reports when a click (or Tab) puts the cursor in it.
private final class FocusReportingTextField: NSTextField {
    var onFocus: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus() }
        return became
    }
}
#endif
