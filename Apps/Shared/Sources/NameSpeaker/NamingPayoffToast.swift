import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The payoff toast after a naming save (glass build of 2026-12-19, decision 1; `naming-coach.md`): "Priya · 14 turns
// labelled. Recognised automatically in new recordings." No Undo: the store has no un-name. It is drawn by
// `discardUndoHost(…)` (`DiscardUndoToast.swift`), which every root already applies outside its sheets, so the toast
// outlives the Name sheet and the Mac's popover, and no root changes.
//
// Every naming save (the sheet, the popover, the coach card, People's inline field, a row's Yes) calls
// `showNamingPayoff` and sets `env.settings.namingCoachDone = true`.

extension EnvironmentValues {
    /// Shows the payoff toast after a naming save. Set by `discardUndoHost(…)`; nil where no host is above.
    /// Callers also set `env.settings.namingCoachDone = true`.
    @Entry var showNamingPayoff: (@MainActor (NamingPayoff) -> Void)? = nil
}

extension NamingPayoff {
    /// How long each of the toast's lines stays (a UI test may hold toasts longer, `toastDuration`).
    static let holdSeconds = 4

    /// The payoff for a save through `NameSpeakerModel.save` or the store's `nameSpeaker`: "recognised automatically"
    /// only when the store kept a voice sample (`NameResult.sampleStored`). When the name was kept but the voice could
    /// not be remembered, `NameSpeakerModel.note(for:)` follows on a line of its own, which the toast shows after the
    /// first ("Name saved. Not enough clear speech to remember the voice yet.").
    static func saved(name: String, turns: Int, result: NameResult?) -> NamingPayoff {
        var payoff = NamingPayoff(name: name, turns: turns, remembered: result?.sampleStored ?? false)
        if let note = NameSpeakerModel.note(for: result) {
            payoff.text += "\n" + note
        }
        return payoff
    }

    /// The toast's lines, shown one after the other.
    var pages: [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }
}

extension NameSpeakerModel {
    /// The name the payoff toast says: the saved person's as stored when one is chosen, else what was typed. Read it
    /// before `save(using:)`.
    var payoffName: String {
        if case .profile(let id) = selection, let profile = profiles.first(where: { $0.id == id }) {
            return profile.name
        }
        return trimmedName
    }
}

/// The payoff toast itself: the kit's glass capsule, one element whose label is the line shown.
struct NamingPayoffToast: View {
    let text: String

    var body: some View {
        GlassToast(text)
            .accessibilityValue(text)
            .staticTextOnMac()
            .accessibilityIdentifier(AX.NamingCoach.payoffToast)
    }
}

#Preview("Naming payoff toast") {
    NamingPayoffToast(text: NamingCoach.payoff(name: "Priya", turns: 14, remembered: true))
        .padding()
}
