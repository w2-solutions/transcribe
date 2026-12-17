import Foundation
import TranscribeCore

// Search by sender (2026-12-17, Liam: "when in People > Shared with you and I click a name can it show just their
// recordings of the person I clicked on in the search screen with the filter applied"; `search-tab.md` "Shared by one
// sender"). A sender is known only by the owner key of their share zones (`SharedSection.ownerKey`) and the name they
// send, so the filter keys on the owner key (`SearchTabFilter.sender`) and the chip and the Person menu read the name
// from Shared with me's sections. Pure.

/// Someone who shares recordings with this account, as Search names them: one per section of Shared with me.
public struct SearchSender: Equatable, Sendable, Identifiable {
    /// The owner's key (`SharedSection.ownerKey`, `SharedItem.ownerKey`): what the filter matches.
    public var ownerKey: String
    /// The name they send ("Sam"; "Someone" until it arrives, as the lists say).
    public var name: String
    /// Their colour on the timeline (`TimelineSenderColours`), when they are linked to a voice; nil otherwise.
    public var slot: Int?

    public var id: String { ownerKey }

    public init(ownerKey: String, name: String, slot: Int? = nil) {
        self.ownerKey = ownerKey; self.name = name; self.slot = slot
    }

    /// The name shown on the chip and in the menu: the name, else "Someone".
    public var shownName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? SharingCopy.someone : trimmed
    }

    /// One sender per section, in the sections' order (by name), with their colour from `slots` (by owner key).
    public static func make(_ sections: [SharedSection], slots: [String: Int] = [:]) -> [SearchSender] {
        sections.map { SearchSender(ownerKey: $0.ownerKey, name: $0.name, slot: slots[$0.ownerKey]) }
    }
}
