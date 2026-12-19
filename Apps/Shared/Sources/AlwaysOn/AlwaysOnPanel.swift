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

/// Always-on's panel (design §11; restyled to board R-iPhone-AlwaysOn in tranche 2.2, `home-timeline.md` "The always-on
/// panel"): the title and Close, the status, three equal save buttons for the buffer as it is now ("Last 5 min", "Last
/// 15 min", "All 48 min"; "Last hour" too when offered), one list card with the field for any other number of minutes
/// ("Last [ 10 ] min", Save; at most what the buffer holds) and the Keep going switch, its footnote, the iPhone's note
/// on recordings saved in the background, and a card with Turn Off Always-On in red. An iPhone sheet with a medium
/// detent (from the Now card, or the old Library's pill) and a Mac popover (from the Now card, or the old sidebar chip).
/// Only the layout changed in 2.2: the wording, the behaviour and every test id are as before.
///
/// Issue #109 (2026-12-19): a line by the save buttons says how far back the buffer reaches and that a save is a copy
/// (`saveButtonsNote`); the Mac adds Choose Span… (`AlwaysOnSpanSheet`); Turn Off asks first while the buffer holds
/// unsaved sound and Keep going is off (`alwaysOnTurnOffQuestion`). Opened from Settings' Save… while always-on is off
/// with its sound kept, it shows only the saves (no Keep going, no Turn Off).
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
    /// The held sound the turn-off question names, while it is asked.
    @State private var offQuestion: TimeInterval?
    /// Mac: Choose Span…'s sheet.
    @State private var isChoosingSpan = false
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
                    ListFootnote(footnote, id: AX.AlwaysOn.panelUnavailable)
                        .padding(.top, 8)
                }
                saveButtons(alwaysOn)
                if alwaysOn.allowsSaving, alwaysOn.keepGoingFrom == nil, !alwaysOn.saveChoiceValues.isEmpty {
                    ListFootnote(AlwaysOnCopy.saveButtonsNote(window: alwaysOn.window), id: AX.AlwaysOn.saveNote)
                        .padding(.top, 8)
                }
                #if os(macOS)
                if alwaysOn.allowsSaving, alwaysOn.spanBounds != nil {
                    chooseSpanButton(alwaysOn)
                }
                #endif
                controlsCard(alwaysOn)
                if env.settings.alwaysOn {
                    ListFootnote(AlwaysOnCopy.keepGoingFootnote(window: alwaysOn.window, platform: alwaysOn.platform),
                                 id: AX.AlwaysOn.keepGoingFootnote)
                        .padding(.top, 8)
                }
                if let footnote = AlwaysOnCopy.backgroundProcessingFootnote(platform: alwaysOn.platform) {
                    ListFootnote(footnote, id: AX.AlwaysOn.backgroundFootnote)
                        .padding(.top, 8)
                }
                if env.settings.alwaysOn { turnOffCard(alwaysOn) }
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, Self.inset)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
        // At the bottom: at the top it would cover the header's Close button for as long as it shows.
        .alwaysOnToast(edge: .bottom, onOpen: { id in
            dismiss()
            onOpen(id)
        })
        .alwaysOnTurnOffQuestion($offQuestion, window: env.alwaysOn.window) { choice in
            turnOff(keepBuffer: choice.keepsBuffer)
        }
        #if os(macOS)
        .sheet(isPresented: $isChoosingSpan) { AlwaysOnSpanSheet() }
        #endif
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
        #if os(iOS)
        // The board's light ground, so the white list cards read on it (R-iPhone-AlwaysOn: #F7F8FA; the kit's ground).
        .presentationBackground(DS.Colour.ground)
        #endif
        #if os(macOS)
        .frame(width: 340)
        .frame(minHeight: 300, maxHeight: 520)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.AlwaysOn.panel)
    }

    // MARK: Sizes (board R-iPhone-AlwaysOn; the Mac's popover is smaller and fixed)

    #if os(macOS)
    private static let inset: CGFloat = 16
    private static let saveHeight: CGFloat = 30
    private static let saveRadius: CGFloat = 8
    private static let rowHeight: CGFloat = 36
    private static let fieldHeight: CGFloat = 24
    private static let closeSize: CGFloat = 24
    #else
    private static let inset: CGFloat = 20
    private static let saveHeight: CGFloat = 48
    private static let saveRadius: CGFloat = 16
    private static let rowHeight: CGFloat = 52
    private static let fieldHeight: CGFloat = 36
    private static let closeSize: CGFloat = 32
    #endif

    // MARK: Parts

    /// "Always-on" (22 bold) and, on the iPhone, a 32 pt round Close in 7 % ink (a 44 pt target).
    private var header: some View {
        HStack(alignment: .center) {
            Text(AlwaysOnCopy.panelTitle)
                .font(DS.Typo.panelTitle)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            #if os(iOS)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: Self.closeSize, height: Self.closeSize)
                    .background(Circle().fill(DS.Colour.neutralFill))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier(AX.AlwaysOn.panelClose)
            #endif
        }
    }

    /// The status glyph and "Listening · last 48 min" (15 pt), with "Saving…" or the Mac's note under it.
    private func statusLine(_ alwaysOn: AlwaysOnController) -> some View {
        let line = alwaysOn.statusText
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: alwaysOn.statusSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(line)
                    .font(DS.Typo.subheadline)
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
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line, alwaysOn.statusNote].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(line)
        .accessibilityIdentifier(AX.AlwaysOn.panelStatus)
    }

    /// The save buttons, equal widths in one row (two rows of two when four don't fit), accent-tinted (board:
    /// 10 % accent, the accent's text colour, 15 pt semibold, 48 high, radius 16). Nothing to save says so instead.
    @ViewBuilder private func saveButtons(_ alwaysOn: AlwaysOnController) -> some View {
        let choices = alwaysOn.saveChoiceValues
        // A stopped microphone (denied, missing, a session that cannot mix) leaves this copy's buffer on disk, still
        // pruned, so what it holds stays savable; only another copy's buffer, or none in this build, offers nothing.
        if !alwaysOn.allowsSaving {
            EmptyView()
        } else if choices.isEmpty {
            Text(AlwaysOnCopy.nothingToSave.text)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .padding(.top, 18)
                .accessibilityIdentifier(AX.AlwaysOn.nothingToSave)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { saveButtonList(choices) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    saveButtonList(choices)
                }
            }
            .disabled(alwaysOn.isSaving || isTurningOff)
            .padding(.top, 16)
        }
    }

    @ViewBuilder private func saveButtonList(_ choices: [SaveChoiceValue]) -> some View {
        ForEach(choices, id: \.self) { choice in
            Button {
                Task { await env.alwaysOn.save(choice) }
            } label: {
                Text(AlwaysOnCopy.saveButton(choice))
                    .font(Self.saveFont)
                    .foregroundStyle(DS.Colour.accentText)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.saveHeight)
                    .background(RoundedRectangle(cornerRadius: Self.saveRadius, style: .continuous)
                        .fill(DS.Colour.accentFill))
                    .contentShape(RoundedRectangle(cornerRadius: Self.saveRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Saves this sound as a recording")
            .accessibilityIdentifier(AX.AlwaysOn.save(minutes: choice.minutes, all: choice.all))
        }
    }

    #if os(macOS)
    private static let saveFont = Font.system(size: 13, weight: .semibold)
    #else
    private static let saveFont = DS.Typo.subheadline.weight(.semibold)
    #endif

    /// One white list card: "Last [ 10 ] min" with Save (when a custom number is offered), then the Keep going switch.
    private func controlsCard(_ alwaysOn: AlwaysOnController) -> some View {
        let choices = alwaysOn.saveChoiceValues
        let offersCustom = alwaysOn.allowsSaving && CustomSave.isOffered(choices)
        // While always-on is off (the panel opened from Settings' Save… over sound it kept), Keep going is not offered.
        let showsKeepGoing = env.settings.alwaysOn || alwaysOn.keepGoingFrom != nil
        return Group {
            if offersCustom || showsKeepGoing {
                ListCard {
                    if offersCustom {
                        customSaveRow(alwaysOn, choices: choices)
                    }
                    if showsKeepGoing { keepGoingRow(alwaysOn) }
                }
                .padding(.top, 12)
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
                    .font(DS.Typo.rowTitle)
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
                    .frame(width: 56, height: Self.fieldHeight)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DS.Colour.sharedOutline, lineWidth: 1))
                    // The platform's least target (44 pt on the iPhone, 32 on the Mac): a fixed 44 made this row 8 pt
                    // taller than the Keep going row under it on the Mac.
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                    .disabled(busy)
                    .accessibilityLabel(AlwaysOnCopy.customSaveFieldLabel)
                    .accessibilityIdentifier(AX.AlwaysOn.customMinutes)
                Text(AlwaysOnCopy.customSaveUnit)
                    .font(DS.Typo.rowTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Button { saveCustom() } label: {
                    Text(AlwaysOnCopy.customSaveButton)
                        .font(Self.saveFont)
                        .foregroundStyle(DS.Colour.onAccent)
                        .padding(.horizontal, 16)
                        .frame(height: Self.fieldHeight)
                        .background(Capsule(style: .continuous).fill(DS.Colour.accent))
                        .frame(minHeight: DS.Space.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.4)
                .accessibilityHint("Saves that many minutes as a recording")
                .accessibilityIdentifier(AX.AlwaysOn.saveCustom)
            }
            .frame(minHeight: Self.rowHeight)
            if let hint = AlwaysOnCopy.customSaveHint(entry) {
                Text(hint)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier(AX.AlwaysOn.customHint)
            }
        }
        .onChange(of: customMinutes) { _, typed in
            let clean = CustomSave.sanitised(typed)
            if clean != typed { customMinutes = clean }
        }
    }

    /// "Keep going" and its switch (board: 52 high, the switch at the trailing edge).
    private func keepGoingRow(_ alwaysOn: AlwaysOnController) -> some View {
        // Off always works where the buffer is this copy's (that saves what it kept), as in the menu bar; on only where
        // always-on can run.
        let enabled = !alwaysOn.isSaving && !isTurningOff && alwaysOn.allowsSaving
            && (alwaysOn.keepGoingFrom != nil || (!alwaysOn.status.isUnavailable && env.settings.alwaysOn))
        return Toggle(isOn: Binding(get: { alwaysOn.keepGoingFrom != nil },
                                    set: { on in Task { await env.alwaysOn.setKeepGoing(on) } })) {
            Text(AlwaysOnCopy.keepGoingTitle)
                .font(DS.Typo.rowTitle)
                .foregroundStyle(DS.Colour.ink)
                #if os(macOS)
                // The Mac's switch sits right beside its label; push it to the trailing edge as on iOS.
                .frame(maxWidth: .infinity, alignment: .leading)
                #endif
        }
        .toggleStyle(.switch)
        .tint(DS.Colour.accent)
        .frame(minHeight: Self.rowHeight)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityIdentifier(AX.AlwaysOn.keepGoing)
    }

    /// A card of its own with "Turn Off Always-On" in red, at the leading edge.
    private func turnOffCard(_ alwaysOn: AlwaysOnController) -> some View {
        ListCard {
            Button(role: .destructive) {
                turnOff()
            } label: {
                Text(AlwaysOnCopy.turnOff)
                    .font(DS.Typo.rowTitle)
                    .foregroundStyle(DS.Colour.destructive)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: Self.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(alwaysOn.isSaving || isTurningOff || !alwaysOn.mayChangeSetting)
            .accessibilityIdentifier(AX.AlwaysOn.turnOff)
        }
        .padding(.top, 18)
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

    /// While the buffer holds sound that isn't saved and Keep going is off, asks first (Keep Until It Expires, Delete
    /// Now, Cancel; issue #109); otherwise off at once. When Keep going holds audio, that is saved first (its toast
    /// shows where the user is next). If that save fails, always-on still turns off; what Keep going kept is kept for
    /// another try, and the toast says so.
    private func turnOff() {
        guard !isTurningOff else { return }
        if let held = env.alwaysOn.turnOffQuestionSeconds() {
            offQuestion = held
        } else {
            turnOff(keepBuffer: false)
        }
    }

    private func turnOff(keepBuffer: Bool) {
        guard !isTurningOff else { return }
        isTurningOff = true
        Task {
            defer { isTurningOff = false }
            await env.alwaysOn.disable(keepBuffer: keepBuffer)
            if !env.settings.alwaysOn { dismiss() }
        }
    }

    #if os(macOS)
    /// Mac: "Choose Span…", under the save buttons: any span of what the buffer holds, picked by its start and end.
    private func chooseSpanButton(_ alwaysOn: AlwaysOnController) -> some View {
        Button { isChoosingSpan = true } label: {
            Text(AlwaysOnCopy.chooseSpan)
                .font(Self.saveFont)
                .foregroundStyle(DS.Colour.accentText)
                .frame(maxWidth: .infinity)
                .frame(height: Self.saveHeight)
                .background(RoundedRectangle(cornerRadius: Self.saveRadius, style: .continuous)
                    .fill(DS.Colour.accentFill))
                .contentShape(RoundedRectangle(cornerRadius: Self.saveRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(alwaysOn.isSaving || isTurningOff)
        .padding(.top, 8)
        .accessibilityIdentifier(AX.AlwaysOn.chooseSpan)
    }
    #endif
}
