import SwiftUI
import TranscribeDesign
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The transcript title's text field (`TranscriptTitle`), a UIKit / AppKit field because it lives in the toolbar: there
/// a SwiftUI `TextField`'s `@FocusState` neither reports the focus a tap gives it nor takes one it is handed (iOS 27,
/// checked on the simulator). This one reports focus both ways, selects all its text as it takes the focus (so typing
/// replaces the title), ends editing on Return and calls `onCancel` for Esc.
struct TitleTextField {
    @Binding var text: String
    let placeholder: String
    @Binding var isFocused: Bool
    let onCancel: () -> Void
    /// Mac: Return or Esc ended the edit (after the field let go of the focus).
    var onKeyboardEnd: (() -> Void)? = nil
}

#if os(iOS)

extension TitleTextField: UIViewRepresentable {
    func makeUIView(context: Context) -> EscapableTextField {
        let field = EscapableTextField()
        field.delegate = context.coordinator
        field.font = UIFont.preferredFont(forTextStyle: .headline)
        field.adjustsFontForContentSizeCategory = true
        field.textAlignment = .center
        field.textColor = UIColor(DS.Colour.ink)
        field.returnKeyType = .done
        field.autocapitalizationType = .sentences
        field.clearButtonMode = .never
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.onEscape = { context.coordinator.parent.onCancel() }
        field.accessibilityIdentifier = AX.Transcript.titleField
        return field
    }

    func updateUIView(_ field: EscapableTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: UIColor(DS.Colour.tertiary),
            // A size smaller than the title, so the whole date fits the field in the navigation bar.
            .font: UIFont.preferredFont(forTextStyle: .subheadline),
        ])
        if isFocused, !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isFocused, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: TitleTextField
        init(_ parent: TitleTextField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
            // After SwiftUI has put the title alone into the field, and after UIKit has placed the caret at the tap.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                guard field.isFirstResponder else { return }
                field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
            }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            if parent.isFocused { parent.isFocused = false }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return false
        }
    }
}

/// A text field that hands Esc from a hardware keyboard to `onEscape`.
final class EscapableTextField: UITextField {
    var onEscape: (() -> Void)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) {
            onEscape?()
            return
        }
        super.pressesBegan(presses, with: event)
    }
}

#else

extension TitleTextField: NSViewRepresentable {
    func makeNSView(context: Context) -> SelectingTextField {
        let field = SelectingTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13, weight: .semibold)
        field.textColor = NSColor(DS.Colour.ink)
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.focused() }
        field.setAccessibilityIdentifier(AX.Transcript.titleField)
        return field
    }

    func updateNSView(_ field: SelectingTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(DS.Colour.tertiary),
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ])
        let editing = field.currentEditor() != nil
        if isFocused, !editing {
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        } else if !isFocused, editing {
            DispatchQueue.main.async { field.window?.makeFirstResponder(nil) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TitleTextField
        init(_ parent: TitleTextField) { self.parent = parent }

        func focused() { if !parent.isFocused { parent.isFocused = true } }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ note: Notification) {
            if parent.isFocused { parent.isFocused = false }
        }

        /// Return or Esc leaves the window with no first responder; the owner puts the keyboard focus back (a click
        /// elsewhere gives it to what was clicked, so only the keys call this). After the edit has ended.
        private func giveFocusBack() {
            guard let onKeyboardEnd = parent.onKeyboardEnd else { return }
            DispatchQueue.main.async { onKeyboardEnd() }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                control.window?.makeFirstResponder(nil)
                giveFocusBack()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                control.window?.makeFirstResponder(nil)
                giveFocusBack()
                return true
            default:
                return false
            }
        }
    }
}

/// A text field that reports when it takes the focus and then selects all of its text.
final class SelectingTextField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onFocus?()
            // After SwiftUI has put the title alone into the field.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in self?.currentEditor()?.selectAll(nil) }
        }
        return became
    }
}

#endif
