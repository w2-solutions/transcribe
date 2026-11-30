import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's title, renamed in place (redesign round 2, D1). One click or tap on the title turns it into a text
/// field in the same place, focused, with all its text selected, so typing replaces it. Return or clicking away saves;
/// Esc cancels; an empty field clears the title, so the recording shows its date again. An untitled recording starts
/// with an empty field whose placeholder is the date title. ⋯ Rename… sets `isEditing` to start the same edit.
///
/// iPhone: the navigation bar's principal item (title over "date · length"; the field alone while editing). Mac: the
/// leading item of the detail column's toolbar (the field takes the title's line; the date line stays).
struct TranscriptTitle: View {
    /// The recording's own title (nil when untitled).
    let title: String?
    /// What an untitled recording shows (`DisplayFormat.cardDate`), also the field's placeholder.
    let dateTitle: String
    /// "Wed 18 Nov · 2:29 pm · 12:48", or the length alone for an untitled recording.
    let subtitle: String
    @Binding var isEditing: Bool
    /// The new title (trimmed; nil to clear it). Called only when it changed.
    let onCommit: (String?) -> Void

    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var cancelled = false
    @FocusState private var focused: Bool

    private var shown: String { title ?? dateTitle }

    var body: some View {
        Group {
            if isEditing { editing } else { label }
        }
        #if os(macOS)
        .padding(.leading, 6)
        .frame(maxWidth: 360, alignment: .leading)
        #endif
        .accessibilityElement(children: .contain)
        #if os(macOS)
        .accessibilityIdentifier(AX.Transcript.macTitle)
        #endif
    }

    // MARK: Showing

    private var label: some View {
        Button {
            isEditing = true
        } label: {
            VStack(alignment: Self.alignment, spacing: 0) {
                Text(shown)
                    .font(Self.titleFont)
                    .foregroundStyle(DS.Colour.ink)
                Text(subtitle)
                    .font(Self.subtitleFont)
                    .foregroundStyle(DS.Colour.secondary)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .help("\(shown)\n\(subtitle)\nClick to rename")
        #endif
        .accessibilityLabel(shown)
        .accessibilityValue(subtitle)
        .accessibilityHint("Renames the recording")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AX.Transcript.title)
    }

    // MARK: Editing

    @ViewBuilder private var editing: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 1) {
            field
            Text(subtitle)
                .font(Self.subtitleFont)
                .foregroundStyle(DS.Colour.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        #else
        field
        #endif
    }

    private var field: some View {
        TextField(dateTitle, text: $text, selection: $selection)
            .textFieldStyle(.plain)
            .font(Self.titleFont)
            .foregroundStyle(DS.Colour.ink)
            .multilineTextAlignment(Self.textAlignment)
            .inputCapitalization(.sentences)
            .submitLabel(.done)
            .focused($focused)
            .onSubmit(commit)
            .onKeyPress(.escape) { cancel(); return .handled }
            #if os(macOS)
            .onExitCommand(perform: cancel)
            #endif
            .onChange(of: focused) { _, isFocused in
                // Clicking or tapping away saves (Esc has already cancelled).
                if !isFocused { commit() }
            }
            .padding(.horizontal, Self.fieldInset)
            .frame(width: Self.fieldWidth, height: Self.fieldHeight)
            .background(RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous).fill(DS.Colour.neutralFill))
            .overlay(RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous)
                .strokeBorder(DS.Colour.accent.opacity(0.6), lineWidth: 1))
            .accessibilityLabel("Title")
            .accessibilityHint("Leave it empty to show the date")
            .accessibilityIdentifier(AX.Transcript.titleField)
            .task { await begin() }
    }

    /// Fills the field with the title, focuses it and selects all of it. A second try a beat later covers the iPhone
    /// menu (⋯ Rename…), whose dismissal can take the focus back.
    private func begin() async {
        cancelled = false
        text = title ?? ""
        await Task.yield()
        focused = true
        selectAll()
        try? await Task.sleep(for: .milliseconds(350))
        guard isEditing, !Task.isCancelled else { return }
        if !focused {
            focused = true
        }
        selectAll()
    }

    private func selectAll() {
        selection = TextSelection(range: text.startIndex..<text.endIndex)
    }

    private func commit() {
        guard isEditing, !cancelled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        let new: String? = trimmed.isEmpty ? nil : trimmed
        if new != title { onCommit(new) }
    }

    private func cancel() {
        guard isEditing else { return }
        cancelled = true
        isEditing = false
    }

    // MARK: Metrics

    #if os(macOS)
    private static let alignment: HorizontalAlignment = .leading
    private static let textAlignment: TextAlignment = .leading
    private static let titleFont = Font.system(size: 13, weight: .semibold)
    private static let subtitleFont = Font.system(size: 11)
    private static let fieldWidth: CGFloat = 280
    private static let fieldHeight: CGFloat = 20
    private static let fieldInset: CGFloat = 4
    private static let fieldRadius: CGFloat = 5
    #else
    private static let alignment: HorizontalAlignment = .center
    private static let textAlignment: TextAlignment = .center
    private static let titleFont = Font.headline
    private static let subtitleFont = Font.caption
    private static let fieldWidth: CGFloat = 240
    private static let fieldHeight: CGFloat = 34
    private static let fieldInset: CGFloat = 10
    private static let fieldRadius: CGFloat = 10
    #endif
}
