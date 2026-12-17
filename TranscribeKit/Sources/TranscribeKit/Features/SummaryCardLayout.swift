import Foundation
import TranscribeCore

/// The Summary card's layout rules for the redesign of 2026-12-16 (`transcript-redesign.md` "Header"; boards
/// T-iPhone-Transcript, T-Mac-Transcript). What the card shows is `SummarySectionModel`'s (`summaries-ui.md`); these
/// only decide how it opens and how an action item's owner is coloured.
public enum SummaryCardLayout {
    /// The card's own width from which the Mac opens it expanded: a transcript pane about 640 wide (the board's
    /// "pane ≥ 640") less its reading margins.
    public static let wideCardWidth: Double = 600

    /// Whether the card opens expanded. The iPhone always opens it collapsed (the 2026-12-11 decision,
    /// `summaries-ui-section.md` "Collapse"). The Mac opens it expanded when its card is at least `wideCardWidth`
    /// wide, as the Mac board draws it, but only under the redesign's new home (`newHome`): the old Mac window keeps
    /// the 2026-12-11 behaviour, which `MacSummaryTests` pins, until the swap. Decided once, at the first width the
    /// card is measured at; a narrower window later never collapses it, and the user's own Show less wins.
    public static func startsExpanded(isMac: Bool, newHome: Bool, cardWidth: Double) -> Bool {
        isMac && newHome && cardWidth >= wideCardWidth
    }
}

/// An action item's owner drawn in their person's colour (the Mac board's owner chip): the owner is matched to a named
/// or auto-labelled speaker of the recording by name, ignoring case and surrounding spaces; anyone else (a name the
/// model wrote that no speaker has, an unnamed "Speaker 2") stays a neutral chip.
public enum SummaryOwnerColours {
    /// The slot each named speaker is drawn in, keyed by their folded name. `speakers` in the recording's order
    /// (ordinal), each with its display name and its slot (`Recording.displaySlots`); when two share a name the first
    /// wins, so the chip never depends on store order.
    public static func table(_ speakers: [(name: String, slot: Int)]) -> [String: Int] {
        var table: [String: Int] = [:]
        for speaker in speakers {
            let key = fold(speaker.name)
            guard !key.isEmpty, table[key] == nil else { continue }
            table[key] = speaker.slot
        }
        return table
    }

    /// The slot an owner is drawn in, nil for a neutral chip.
    public static func slot(owner: String, in table: [String: Int]) -> Int? {
        let key = fold(owner)
        return key.isEmpty ? nil : table[key]
    }

    static func fold(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
