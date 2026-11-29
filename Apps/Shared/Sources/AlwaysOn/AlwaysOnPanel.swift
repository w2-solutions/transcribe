import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

extension AlwaysOnController {
    /// The status line the pill, the panel, the Mac sidebar chip and Settings show ("Listening · last 48 min",
    /// "Keep going · 1 h 12 min kept", "Paused while recording").
    var statusText: String {
        AlwaysOnCopy.status(status, keepGoing: keepGoingFrom != nil, keptSeconds: keptSeconds,
                            bufferedSeconds: bufferedSeconds, platform: platform)
    }

    /// A second line under the status where one helps: "Saving…" while a save is written, the Mac's silent
    /// microphone ("The Mac's lid may be closed.").
    var statusNote: String? { AlwaysOnCopy.statusNote(status, platform: platform, saving: isSaving) }

    /// The status glyph: an ear while listening or starting, a paused ear otherwise.
    var statusSymbol: String {
        switch status {
        case .listening, .starting: "ear"
        case .off, .unavailable: "exclamationmark.circle"
        case .paused, .needsYou: "pause.circle"
        }
    }
}

/// Always-on's panel (design §11): the status, the save buttons for the buffer as it is now ("Last 5 min", "Last 15
/// min", "Last hour", "All 7 min"), a field for any other number of minutes ("Last [ 10 ] min", Save; at most what the
/// buffer holds), the Keep going switch with its footnote, the iPhone's note on recordings saved in the background,
/// and Turn Off Always-On. An iPhone sheet with a medium detent (from the Library's pill) and a Mac
/// popover (from the sidebar chip).
///
/// The buttons and the Keep going switch are disabled while a save runs, and the status's second line reads "Saving…".
/// A save's toast shows inside the panel, where the user acted, at its bottom edge (clear of Close); Open (`onOpen`)
/// closes the panel first.
struct AlwaysOnPanel: View {
    /// Opens a saved recording: the iPhone's router, or the Mac's selection.
    let onOpen: (UUID) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var isTurningOff = false
    /// What is typed in the "Last N min" field (digits only; `CustomSave` reads it).
    @State private var customMinutes = ""
    @FocusState private var customFocused: Bool
    /// The iPhone sheet's height: it grows to large while the field has the keyboard, which would cover a medium sheet.
    @State private var detent: PresentationDetent = .medium

    /// How often the panel re-reads the buffer while open, so "Listening · last N min" and the save buttons follow
    /// the open segment's sound between segment closes (once a minute).
    static let refreshInterval: Duration = .seconds(15)

    var body: some View {
        let alwaysOn = env.alwaysOn
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                statusLine(alwaysOn)
                if let footnote = alwaysOn.unavailableFootnote(whileOff: false) {
                    note(footnote, id: AX.AlwaysOn.panelUnavailable)
                }
                saveSection(alwaysOn)
                keepGoingSection(alwaysOn)
                if let footnote = AlwaysOnCopy.backgroundProcessingFootnote(platform: alwaysOn.platform) {
                    note(footnote, id: AX.AlwaysOn.backgroundFootnote).padding(.top, 10)
                }
                turnOffButton(alwaysOn)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
        // At the bottom: at the top it would cover the header's Close button for as long as it shows.
        .alwaysOnToast(edge: .bottom, onOpen: { id in
            dismiss()
            onOpen(id)
        })
        .task {
            while !Task.isCancelled {
                env.alwaysOn.refreshBuffer()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: customFocused) { _, focused in
            if focused { detent = .large }
        }
        .presentationDragIndicator(.visible)
        #if os(macOS)
        .frame(width: 340)
        .frame(minHeight: 300, maxHeight: 520)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.AlwaysOn.panel)
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center) {
            Text(AlwaysOnCopy.panelTitle)
                .font(DS.Typo.panelTitle)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            #if os(iOS)
            GlassCircleButton(systemImage: "xmark", accessibilityLabel: "Close") { dismiss() }
                .accessibilityIdentifier(AX.AlwaysOn.panelClose)
            #endif
        }
    }

    private func statusLine(_ alwaysOn: AlwaysOnController) -> some View {
        let line = alwaysOn.statusText
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: alwaysOn.statusSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(line)
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(DS.Colour.ink)
            if let note = alwaysOn.statusNote {
                Text(note)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.leading, 23)
            }
        }
        .padding(.top, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line, alwaysOn.statusNote].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(line)
        .accessibilityIdentifier(AX.AlwaysOn.panelStatus)
    }

    @ViewBuilder private func saveSection(_ alwaysOn: AlwaysOnController) -> some View {
        let choices = alwaysOn.saveChoiceValues
        // A stopped microphone (denied, missing, a session that cannot mix) leaves this copy's buffer on disk, still
        // pruned, so what it holds stays savable; only another copy's buffer, or none in this build, offers nothing.
        if !alwaysOn.status.allowsSaving {
            EmptyView()
        } else if choices.isEmpty {
            Text(AlwaysOnCopy.nothingToSave.text)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .padding(.top, 18)
                .accessibilityIdentifier(AX.AlwaysOn.nothingToSave)
        } else {
            HStack(spacing: 8) {
                ForEach(choices, id: \.self) { choice in
                    GlassCapsuleButton(AlwaysOnCopy.saveButton(choice), height: 44) {
                        Task { await env.alwaysOn.save(choice) }
                    }
                    .glassCapsuleCompact()
                    .accessibilityHint("Saves this sound as a recording")
                    .accessibilityIdentifier(AX.AlwaysOn.save(minutes: choice.minutes, all: choice.all))
                }
            }
            .glassCapsuleFullWidth()
            .disabled(alwaysOn.isSaving || isTurningOff)
            .padding(.top, 16)
            if CustomSave.isOffered(choices) {
                customSaveRow(alwaysOn, choices: choices)
            }
        }
    }

    /// "Last [ 10 ] min" and Save: any number of minutes up to what the buffer holds. Save is enabled only for a
    /// number that can be saved, and a line under the row says why another cannot.
    private func customSaveRow(_ alwaysOn: AlwaysOnController, choices: [SaveChoiceValue]) -> some View {
        let entry = CustomSave.resolve(customMinutes, choices: choices)
        let busy = alwaysOn.isSaving || isTurningOff
        var canSave = false
        if case .valid = entry { canSave = !busy }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(AlwaysOnCopy.customSavePrefix)
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityHidden(true)
                TextField(AlwaysOnCopy.customSavePrompt, text: $customMinutes)
                    .textFieldStyle(.plain)
                    .numberPadKeyboard()
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(DS.Colour.ink)
                    .focused($customFocused)
                    .onSubmit { saveCustom() }
                    .frame(width: 56)
                    .frame(minHeight: 44)
                    .background(DS.Colour.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.Colour.divider))
                    .disabled(busy)
                    .accessibilityLabel(AlwaysOnCopy.customSaveFieldLabel)
                    .accessibilityIdentifier(AX.AlwaysOn.customMinutes)
                Text(AlwaysOnCopy.customSaveUnit)
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                GlassCapsuleButton(AlwaysOnCopy.customSaveButton, height: 44) { saveCustom() }
                    .glassCapsuleCompact()
                    .disabled(!canSave)
                    .accessibilityHint("Saves that many minutes as a recording")
                    .accessibilityIdentifier(AX.AlwaysOn.saveCustom)
            }
            if let hint = AlwaysOnCopy.customSaveHint(entry) {
                note(hint, id: AX.AlwaysOn.customHint)
            }
        }
        .padding(.top, 10)
        .onChange(of: customMinutes) { _, typed in
            let clean = CustomSave.sanitised(typed)
            if clean != typed { customMinutes = clean }
        }
    }

    private func keepGoingSection(_ alwaysOn: AlwaysOnController) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsCard {
                ToggleRow(systemImage: "infinity", tint: .accent, title: AlwaysOnCopy.keepGoingTitle,
                          isOn: Binding(get: { alwaysOn.keepGoingFrom != nil },
                                        set: { on in Task { await env.alwaysOn.setKeepGoing(on) } }),
                          // Off always works where the buffer is this copy's (that saves what it kept), as in the
                          // menu bar; on only where always-on can run.
                          isEnabled: !alwaysOn.isSaving && !isTurningOff && alwaysOn.status.allowsSaving
                              && (alwaysOn.keepGoingFrom != nil || !alwaysOn.status.isUnavailable))
                    .accessibilityIdentifier(AX.AlwaysOn.keepGoing)
            }
            note(AlwaysOnCopy.keepGoingFootnote(since: alwaysOn.keepGoingFrom), id: AX.AlwaysOn.keepGoingFootnote)
                .padding(.horizontal, 16)
                .padding(.top, 6)
        }
        .padding(.top, 18)
    }

    private func turnOffButton(_ alwaysOn: AlwaysOnController) -> some View {
        Button(role: .destructive) {
            turnOff()
        } label: {
            Text(AlwaysOnCopy.turnOff)
                .font(.body.weight(.semibold))
                .foregroundStyle(DS.Colour.destructive)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(alwaysOn.isSaving || isTurningOff || !alwaysOn.mayChangeSetting)
        .padding(.top, 14)
        .accessibilityIdentifier(AX.AlwaysOn.turnOff)
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
            .accessibilityIdentifier(id)
    }

    // MARK: Actions

    /// Saves the minutes typed in the field, read again against the buffer as it is now; the field is cleared and
    /// gives up the keyboard, so the toast shows.
    private func saveCustom() {
        let alwaysOn = env.alwaysOn
        guard !alwaysOn.isSaving, !isTurningOff,
              case .valid(let choice) = CustomSave.resolve(customMinutes, choices: alwaysOn.saveChoiceValues) else { return }
        customFocused = false
        customMinutes = ""
        Task { await alwaysOn.save(choice) }
    }

    /// Off at once; when Keep going holds audio, that is saved first (its toast shows where the user is next). If
    /// that save fails, always-on still turns off; what Keep going kept is kept for another try, and the toast says so.
    private func turnOff() {
        guard !isTurningOff else { return }
        isTurningOff = true
        Task {
            defer { isTurningOff = false }
            await env.alwaysOn.disable()
            if !env.settings.alwaysOn { dismiss() }
        }
    }
}
