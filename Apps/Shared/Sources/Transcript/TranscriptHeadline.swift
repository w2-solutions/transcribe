import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The header's title block (`transcript-redesign.md` "Header"): the title (24 pt bold on the
/// iPhone, 22 on the Mac), renamed in place, over "Yesterday · 4:10 pm · 42 min · Work" whose space name opens the
/// space control. In the content, not the toolbar, so a plain SwiftUI field takes the focus (the old root's toolbar
/// title needed a UIKit / AppKit field; both went at the swap, 2026-12-16). `TranscriptHeading` for what shows,
/// `TitleEdit` for what a rename saves.
///
/// As the old title did (restored in tranche 3b): the field selects the whole title as it takes the focus, so typing
/// replaces it (a second tap or click on a titled recording, ⋯ Rename…, a row's Rename…); Return saves, Esc cancels,
/// and either then calls `transcriptTitleKeyboardEnd`, with which the Mac gives the keyboard focus back to the
/// transcript (or to the timeline after a row's Rename…). A tap or click elsewhere saves without calling it.
struct TranscriptHeadline: View {
    let title: String?
    let autoTitle: String?
    let dateTitle: String
    let subtitle: TranscriptSubtitle
    @Binding var isEditing: Bool
    /// The new title (trimmed; nil clears it). Called only when it differs from the title the edit began with.
    let onCommit: (String?) -> Void
    /// The space name was tapped (opens the space control). Nil: plain text (a recording being processed).
    let onSpace: (() -> Void)?

    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var original: String?
    @FocusState private var focused: Bool
    @Environment(\.transcriptTitleKeyboardEnd) private var keyboardEnd

    private var shown: String { TranscriptHeading.title(typedTitle: title, autoTitle: autoTitle, dateTitle: dateTitle) }
    private var placeholder: String { TranscriptHeading.placeholder(autoTitle: autoTitle, dateTitle: dateTitle) }

    private static var titleSize: CGFloat {
        #if os(macOS)
        22
        #else
        24
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleLine
            subtitleLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Transcript.headline)
        .onChange(of: isEditing, initial: true) { _, editing in
            if editing, !focused { begin() }
            if !editing, focused { focused = false }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused { selectAllSoon() }
            if !isFocused, isEditing { end() }
        }
    }

    @ViewBuilder private var titleLine: some View {
        if isEditing {
            TextField(placeholder, text: $text, selection: $selection)
                .textFieldStyle(.plain)
                .scaledFont(size: Self.titleSize, weight: .bold, relativeTo: .title2)
                .foregroundStyle(DS.Colour.ink)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit {
                    focused = false
                    giveFocusBack()
                }
                .onKeyPress(.escape) {
                    cancel()
                    return .handled
                }
                #if os(macOS)
                // Esc as the system's Cancel command, should the field's editor take the key first.
                .onExitCommand { cancel() }
                #endif
                .accessibilityLabel("Title")
                .accessibilityIdentifier(AX.Transcript.titleField)
        } else {
            Text(shown)
                .scaledFont(size: Self.titleSize, weight: .bold, relativeTo: .title2)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .onTapGesture { isEditing = true }
                .accessibilityAddTraits([.isHeader, .isButton])
                .accessibilityLabel(shown)
                .accessibilityValue(title == nil && autoTitle != nil ? "Automatic title" : "")
                .accessibilityHint("Renames the recording")
                .accessibilityIdentifier(AX.Transcript.title)
        }
    }

    private var subtitleLine: some View {
        HStack(spacing: 0) {
            Text(subtitle.lead)
                .foregroundStyle(DS.Colour.secondary)
            if let onSpace {
                Button(action: onSpace) {
                    Text(subtitle.space)
                        .foregroundStyle(subtitle.hasSpace ? DS.Colour.ink : DS.Colour.secondary)
                        .underline(!subtitle.hasSpace, pattern: .dot)
                        .phoneHitHeight(drawn: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(TranscriptSpaceControl.accessibilityLabel(subtitle))
                .accessibilityHint(TranscriptSpaceControl.hint)
                .accessibilityIdentifier(AX.Transcript.space)
            } else {
                Text(subtitle.space)
                    .foregroundStyle(DS.Colour.secondary)
            }
        }
        .font(DS.Typo.subheadline)
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(subtitle.text)
        .accessibilityIdentifier(AX.Transcript.subtitle)
    }

    private func begin() {
        original = title
        text = title ?? ""
        selection = nil
        Task { @MainActor in focused = true }
    }

    /// Once the field has the focus (and the system has placed its caret at the tap), the whole title is selected.
    private func selectAllSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard focused, isEditing else { return }
            selection = TextSelection(range: text.startIndex..<text.endIndex)
        }
    }

    /// Esc: the title as it was, and the edit ends without saving.
    private func cancel() {
        guard isEditing else { return }
        text = original ?? ""
        isEditing = false
        giveFocusBack()
    }

    /// Return or Esc ended the edit: whoever placed the transcript puts the keyboard focus back (the Mac), after the
    /// field has let go of it.
    private func giveFocusBack() {
        guard let keyboardEnd else { return }
        DispatchQueue.main.async { keyboardEnd() }
    }

    private func end() {
        isEditing = false
        let outcome = TitleEdit.outcome(original: original, typed: text)
        guard outcome != .unchanged else { return }
        onCommit(outcome.newTitle)
    }
}
