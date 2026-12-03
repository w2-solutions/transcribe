import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's title, renamed in place (redesign round 2, D1). One click or tap on the title turns it into a text
/// field in the same place, focused, with all its text selected, so typing replaces it. Return or clicking away saves;
/// Esc cancels; an empty field clears the title, so the recording shows its automatic title (from its summary) or its
/// date again. An untitled recording starts with an empty field whose placeholder is the automatic title, else the date
/// title: the automatic title is never put into the field as text, so whatever is typed is saved as the user's title.
/// ⋯ Rename… sets `isEditing` to start the same edit.
///
/// The title is always a text field drawn as plain text (`TitleTextField`, a UIKit / AppKit field: in the toolbar a
/// SwiftUI field's focus state does not work), so the system's own tap or click focuses it. iPhone: the navigation bar's
/// principal item, the title over "date · length" (the date line hides while editing). Mac: the leading item of the
/// detail column's toolbar, the title over its date line.
struct TranscriptTitle: View {
    /// The recording's own title (nil when untitled).
    let title: String?
    /// The automatic title from the recording's summary (`Recording.autoTitle`), shown while there is no typed title.
    let autoTitle: String?
    /// What an untitled recording shows (`DisplayFormat.cardDate`), also the field's placeholder.
    let dateTitle: String
    /// "Wed 18 Nov · 2:29 pm · 12:48", or the length alone when the heading is the date
    /// (`TranscriptHeading.subtitle`).
    let subtitle: String
    @Binding var isEditing: Bool
    /// The new title (trimmed; nil to clear it). Called only when it differs from the title the edit started from.
    let onCommit: (String?) -> Void
    /// Return or Esc ended the edit (not a click elsewhere): the Mac gives the keyboard focus back to where the rename
    /// came from (the transcript, or the list for a row's Rename…), so Space and the arrow keys work again at once.
    var onKeyboardEnd: (() -> Void)? = nil

    @State private var text = ""
    @State private var cancelled = false
    @State private var focused = false
    /// The title when the edit began. A rename that syncs in while the field has focus is not undone by leaving the
    /// field untouched: only a change from this is saved.
    @State private var original: String?

    private var shown: String { TranscriptHeading.title(typedTitle: title, autoTitle: autoTitle, dateTitle: dateTitle) }
    private var placeholder: String { TranscriptHeading.placeholder(autoTitle: autoTitle, dateTitle: dateTitle) }

    var body: some View {
        VStack(alignment: Self.alignment, spacing: Self.lineSpacing) {
            field
            if showsSubtitle {
                Text(subtitle)
                    .font(Self.subtitleFont)
                    .foregroundStyle(DS.Colour.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityLabel(subtitle)
            }
        }
        #if os(macOS)
        .padding(.leading, 6)
        .fixedSize(horizontal: true, vertical: false)
        .help("\(shown)\n\(subtitle)")
        #endif
        .onAppear { text = shown }
        .onChange(of: shown) { _, new in if !focused { text = new } }
        .onChange(of: isEditing) { _, editing in
            // ⋯ Rename… (or the Mac's rename request) asks for the edit; ending it elsewhere puts the focus down.
            if editing, !focused { focused = true } else if !editing, focused { focused = false }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused { begin() } else { end() }
        }
        .accessibilityElement(children: .contain)
        // "Automatic title" while the title shown is the summary's (no mark is drawn; UI tests read it here).
        .accessibilityValue(isAuto ? Self.automaticTitle : "")
        .accessibilityIdentifier(AX.Transcript.title)
    }

    /// The title shown is the automatic one: no typed title, and the summary gave one.
    private var isAuto: Bool { title == nil && autoTitle != nil }

    static let automaticTitle = "Automatic title"

    private var showsSubtitle: Bool {
        #if os(macOS)
        true
        #else
        !focused
        #endif
    }

    private var field: some View {
        TitleTextField(text: $text, placeholder: placeholder, isFocused: $focused, onCancel: cancel,
                       onKeyboardEnd: onKeyboardEnd)
            .padding(.horizontal, focused ? Self.fieldInset : 0)
            #if os(macOS)
            // An AppKit field has no width of its own in the toolbar (it collapsed to "Wed", or pushed the title over
            // the list column): the title's measured width, kept between bounds that fit the 960 pt window.
            .frame(width: macFieldWidth)
            #else
            .frame(maxWidth: Self.fieldWidth)
            #endif
            .frame(height: focused ? Self.fieldHeight : Self.textHeight)
            .background {
                if focused {
                    RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous).fill(DS.Colour.neutralFill)
                }
            }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous)
                        .strokeBorder(DS.Colour.accent.opacity(0.6), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(focused ? "Title" : shown)
            .accessibilityHint(hint)
    }

    /// VoiceOver's hint: while editing, what an empty field leaves ("Automatic title. Leave it empty to use the
    /// automatic title" when there is one); otherwise that a tap renames (saying first when the title is automatic).
    private var hint: String {
        if focused {
            return autoTitle == nil ? "Leave it empty to show the date"
                : "\(Self.automaticTitle). Leave it empty to use the automatic title"
        }
        return isAuto ? "\(Self.automaticTitle). Renames the recording" : "Renames the recording"
    }

    // MARK: Editing

    /// The field took the focus (a tap, a click or Rename…): it holds the typed title alone (empty when untitled, so
    /// the automatic title or the date shows as the placeholder), all selected.
    private func begin() {
        cancelled = false
        if !isEditing { isEditing = true }
        original = title
        // The field selects all of it as it takes the focus.
        text = title ?? ""
    }

    /// The focus went (Return, a tap or click elsewhere, Esc): save unless Esc cancelled, then show the title again.
    private func end() {
        defer {
            if isEditing { isEditing = false }
            cancelled = false
        }
        guard !cancelled else { text = shown; return }
        // `TitleEdit`: an empty field on an untitled recording changes nothing (the automatic title stays automatic);
        // typing the automatic title makes it the user's own.
        let outcome = TitleEdit.outcome(original: original, typed: text)
        guard outcome != .unchanged else {
            // Nothing typed: show the title as it is now (a rename from another device may have arrived meanwhile).
            text = shown
            return
        }
        let new = outcome.newTitle
        // Until the store's change arrives, show what was typed (or, for an empty field, the automatic title or the date).
        text = new ?? placeholder
        onCommit(new)
    }

    private func cancel() {
        guard focused else { return }
        cancelled = true
        focused = false
    }

    // MARK: Metrics

    #if os(macOS)
    /// The field's width: what it shows (the typed text, else the placeholder) measured in the title font, at least
    /// `minFieldWidth` (`editingMinWidth` while editing, room to type) and at most `fieldWidth`.
    private var macFieldWidth: CGFloat {
        let shownText = text.isEmpty ? placeholder : text
        let measured = (shownText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        let inset = focused ? Self.fieldInset * 2 : 0
        let floor = focused ? Self.editingMinWidth : Self.minFieldWidth
        return min(max(ceil(measured) + 6 + inset, floor), Self.fieldWidth)
    }

    private static let minFieldWidth: CGFloat = 60
    private static let editingMinWidth: CGFloat = 200
    private static let alignment: HorizontalAlignment = .leading
    private static let textAlignment: TextAlignment = .leading
    private static let lineSpacing: CGFloat = 0
    private static let titleFont = Font.system(size: 13, weight: .semibold)
    private static let subtitleFont = Font.system(size: 11)
    private static let fieldWidth: CGFloat = 280
    private static let fieldHeight: CGFloat = 20
    private static let textHeight: CGFloat = 17
    private static let fieldInset: CGFloat = 4
    private static let fieldRadius: CGFloat = 5
    #else
    private static let alignment: HorizontalAlignment = .center
    private static let textAlignment: TextAlignment = .center
    private static let lineSpacing: CGFloat = 0
    private static let titleFont = Font.headline
    private static let subtitleFont = Font.caption
    private static let fieldWidth: CGFloat = 200
    private static let fieldHeight: CGFloat = 34
    private static let textHeight: CGFloat = 24
    private static let fieldInset: CGFloat = 8
    private static let fieldRadius: CGFloat = 10
    #endif
}
