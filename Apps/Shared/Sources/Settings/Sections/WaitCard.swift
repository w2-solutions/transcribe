import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "When a model isn't ready" (`model-providers.md` D10, `model-providers-ui.md` "The wait"): one row, "If a preferred
/// model isn't ready", whose menu chooses Use the next one (0, the default), Wait up to 5, 15 or 30 minutes or 1 hour,
/// or Custom…, which shows a second row, "Wait up to [ 20 ] minutes". The stored setting is the minutes, 0 to 1,440,
/// synced with the list; a stored value that is not a preset shows as Custom with its number. The footnote follows
/// what is stored. Every choice and label is `WaitChoice`'s; this view only draws them.
///
/// What is typed is saved when it is submitted and when the field is left, never on each keystroke; an entry that is
/// not a whole number from 1 to 1,440 is not saved, and the amber hint says what to type. Custom left empty goes back
/// to what is stored. On the iPhone the number pad gets a Done above it, since it has no Return. Disabled while the
/// list can't be edited (D3a).
///
/// With `instructions` (the iPhone's Summaries page, board S-iPhone-Summaries) the card is drawn in the redesign's list
/// look: the row's value under its title, the Summary instructions row under it in the same card, and the footnote only
/// while summaries wait (with no wait the list note already says the first ready model is used).
struct WaitCard: View {
    /// The Summary instructions row that shares the card on the iPhone's page: its value ("Default" or "Custom") and
    /// what opening it does.
    struct InstructionsRow {
        let value: String
        let open: () -> Void
    }

    let ranking: ModelRanking
    /// What saving answered (the section shows "Your model list is full…").
    var onResult: (ModelRanking.EditResult) -> Void = { _ in }
    /// The field got or lost the keyboard (the iPhone page scrolls the whole row above the keyboard's Done).
    var onFocus: (Bool) -> Void = { _ in }
    /// The Summary instructions row in the same card (list look only); nil: none.
    var instructions: InstructionsRow? = nil
    /// The iPhone's list look (its Models page); `instructions` implies it. False: the Mac's card.
    var listLook = false

    private var isList: Bool { listLook || instructions != nil }

    @State private var text = ""
    @State private var invalid = false
    /// Custom was chosen and nothing is saved from it yet (the stored wait may still be a preset or 0).
    @State private var customChosen = false
    /// What the field last showed of the stored wait (on appearing, after a save, from another device). Leaving the
    /// field with this text untouched saves nothing, so a field that kept the keyboard never writes an old number back
    /// over another device's newer one.
    @State private var shown = ""
    @FocusState private var focused: Bool

    private var stored: Int { ranking.waitMinutes }
    private var choice: WaitChoice { customChosen ? .custom : WaitChoice(minutes: stored) }

    var body: some View {
        VStack(alignment: .leading, spacing: isList ? SettingsListMetrics.pageSpacing : 0) {
            if isList {
                ListCard {
                    choiceMenu
                        .disabled(!ranking.editable)
                    if choice == .custom {
                        customRow
                            .disabled(!ranking.editable)
                    }
                    if let instructions {
                        Button(action: instructions.open) {
                            SettingsListRow(SummaryCopy.instructionsHeader, value: instructions.value,
                                            accessory: .chevron)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Summaries.instructionsRow)
                    }
                }
            } else {
                SettingsCard {
                    choiceMenu
                    if choice == .custom {
                        customRow
                    }
                }
                .disabled(!ranking.editable)
            }
            if invalid && choice == .custom {
                AmberNote(text: SummaryCopy.waitHint, inset: isList ? 4 : 16)
                    .accessibilityIdentifier(AX.Summaries.waitHint)
            }
            if !isList {
                SettingsFootnote(WaitChoice.footnote(minutes: stored))
                    .accessibilityIdentifier(AX.Summaries.waitFootnote)
            } else if stored > 0 {
                ListFootnote(WaitChoice.footnote(minutes: stored), id: AX.Summaries.waitFootnote)
            }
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
        .onAppear { showStored(stored) }
        // Another device changed the wait, or this one saved it: show the saved value unless something else is being
        // typed (a field that has the keyboard but still shows the old value follows too).
        .onChange(of: ranking.waitMinutes) { _, minutes in
            guard !focused || text == shown else { return }
            showStored(minutes)
            invalid = false
            if !focused { customChosen = false }
        }
        .onChange(of: focused) { _, isFocused in
            onFocus(isFocused)
            // Saved on leaving the field, only while it still shows (choosing a preset removes it first).
            guard !isFocused, choice == .custom else { return }
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                leaveEmpty()
            } else if text == shown {
                // Nothing typed: nothing to save.
                invalid = false
                customChosen = false
            } else {
                save()
            }
        }
    }

    // MARK: The choice

    private var choiceMenu: some View {
        Menu {
            Picker(SummaryCopy.waitRow, selection: Binding(get: { choice }, set: { choose($0) })) {
                ForEach(WaitChoice.all) { option in
                    Text(option.title)
                        .tag(option)
                        .accessibilityIdentifier(AX.Summaries.waitOption(option.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if !isList {
                ValueRow(systemImage: "hourglass", tint: .neutral, title: SummaryCopy.waitRow, value: choice.value,
                         accessory: .menu)
                    .multilineTextAlignment(.leading)
            } else {
                // The board's row: the choice under the title, up-and-down chevrons at the right.
                SettingsListRow(SummaryCopy.waitRow, subtitle: choice.value, accessory: .menu)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(choice.value)
        .accessibilityIdentifier(AX.Summaries.waitChoice)
    }

    private func choose(_ option: WaitChoice) {
        invalid = false
        guard let minutes = option.minutes else {
            // Custom…: the field shows (empty unless the stored wait is already a custom one) and takes the keyboard.
            customChosen = true
            showStored(stored)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                focused = true
            }
            return
        }
        customChosen = false
        if minutes != stored { onResult(ranking.setWait(minutes)) }
        showStored(ranking.waitMinutes)
    }

    /// The field shows the stored wait (empty unless it is a custom one), and remembers it as untouched.
    private func showStored(_ minutes: Int) {
        text = WaitChoice.fieldText(minutes: minutes)
        shown = text
    }

    // MARK: Custom

    #if os(macOS)
    private static let textLeading: CGFloat = 12
    private static let rowHeight: CGFloat = 36
    #else
    /// Under the menu row's title, past its icon tile.
    private static let textLeading: CGFloat = 58
    private static let rowHeight: CGFloat = DS.Size.settingsRow
    #endif

    /// "Wait up to [ 20 ] minutes", read as one sentence; VoiceOver reads the field as "Minutes to wait".
    private var customRow: some View {
        HStack(spacing: 8) {
            Text(SummaryCopy.waitCustomLead)
                .font(DS.Typo.rowTitle)
                .tracking(-0.2)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityHidden(true)
            TextField(SummaryCopy.waitFieldLabel, text: $text, prompt: Text(verbatim: "20"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
                .focused($focused)
                .onSubmit(save)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .accessibilityLabel(SummaryCopy.waitFieldLabel)
                .accessibilityIdentifier(AX.Summaries.waitMinutes)
            Text(WaitEntry.unit(text))
                .font(DS.Typo.rowTitle)
                .tracking(-0.2)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        // In the list look the card insets its rows itself.
        .padding(.leading, isList ? 0 : Self.textLeading)
        .padding(.trailing, isList ? 0 : ModelListCard.inset)
        .frame(minHeight: Self.rowHeight)
    }

    private func save() {
        guard let minutes = WaitEntry.minutes(text) else {
            invalid = true
            return
        }
        invalid = false
        text = String(minutes)
        // From here the stored wait decides what shows: a typed preset reads as that preset, anything else as Custom.
        customChosen = false
        if minutes != stored { onResult(ranking.setWait(minutes)) }
        // What is stored now (the typed value, or the old one if the edit was refused) is what the field shows.
        if ranking.waitMinutes == minutes { shown = text } else { showStored(ranking.waitMinutes) }
    }

    /// Custom left empty: back to what is stored (Custom closes again unless the stored wait is a custom one).
    private func leaveEmpty() {
        invalid = false
        customChosen = false
        showStored(stored)
    }
}

/// A note in amber under a Settings card, as a footnote is placed: an entry that can't be saved, a list that is full.
struct AmberNote: View {
    let text: String
    /// 16 under the older cards; 4 under a `ListCard`, as its footnotes are.
    var inset: CGFloat = 16

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.warningText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, inset)
            .padding(.top, inset == 16 ? 6 : 0)
    }
}
