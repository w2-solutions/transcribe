import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "Wait for a model higher up" (`model-providers.md` D10, §8): minutes, 0 to 1,440, synced with the list. What is
/// typed is saved when it is submitted and when the field is left, never on each keystroke; an entry that is not a
/// whole number in that range is not saved, and the amber hint says what to type. On the iPhone the number pad gets a
/// Done above it, since it has no Return. Disabled while the list can't be edited (D3a).
struct WaitCard: View {
    let ranking: ModelRanking
    /// What saving answered (the section shows "Your model list is full…").
    var onResult: (ModelRanking.EditResult) -> Void = { _ in }
    /// The field got or lost the keyboard (the iPhone page scrolls the whole row above the keyboard's Done).
    var onFocus: (Bool) -> Void = { _ in }

    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsCard {
                HStack(spacing: 8) {
                    Text(SummaryCopy.waitRow)
                        .font(DS.Typo.rowTitle)
                        .tracking(-0.2)
                        .foregroundStyle(DS.Colour.ink)
                    Spacer(minLength: 8)
                    TextField(SummaryCopy.waitRow, text: $text, prompt: Text(verbatim: "0"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .focused($focused)
                        .onSubmit(save)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .accessibilityLabel(SummaryCopy.waitRow)
                        .accessibilityIdentifier(AX.Summaries.waitMinutes)
                    Text(SummaryCopy.minutesUnit)
                        .font(.callout)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, ModelListCard.inset)
                .frame(minHeight: 44)
                .disabled(!ranking.editable)
            }
            if invalid {
                AmberNote(text: SummaryCopy.waitHint)
                    .accessibilityIdentifier(AX.Summaries.waitHint)
            }
            SettingsFootnote(SummaryCopy.waitFootnote)
        }
        #if os(iOS)
        // The number pad has no Return: Done above it ends the entry, which saves it.
        .toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(SummaryCopy.done) { focused = false }
                        .accessibilityIdentifier(AX.Summaries.waitDone)
                }
            }
        }
        #endif
        .onAppear { text = String(ranking.waitMinutes) }
        // Another device changed the wait, or this one saved it: show the saved value unless it is being typed.
        .onChange(of: ranking.waitMinutes) { _, minutes in
            if !focused { text = String(minutes); invalid = false }
        }
        .onChange(of: focused) { _, isFocused in
            onFocus(isFocused)
            #if os(iOS)
            // The number pad's caret can land before the "0", so typing 15 would read 150: start from an empty field
            // (the prompt still shows 0), and an entry left empty keeps the saved value.
            if isFocused {
                if text == "0" { text = "" }
                return
            }
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                text = String(ranking.waitMinutes)
                invalid = false
                return
            }
            #endif
            if !isFocused { save() }
        }
    }

    private func save() {
        guard let minutes = WaitEntry.minutes(text) else {
            invalid = true
            return
        }
        invalid = false
        text = String(minutes)
        guard minutes != ranking.waitMinutes else { return }
        onResult(ranking.setWait(minutes))
    }
}

/// A note in amber under a Settings card, as a footnote is placed: an entry that can't be saved, a list that is full.
struct AmberNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.warningText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }
}
