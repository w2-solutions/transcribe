import Foundation
import TranscribeCore

// The new share sheet (redesign of 2026-12-16, `contact-sharing.md` "The share sheet"; boards SH-iPhone-ShareSheet and
// SH-iPhone-Paired): one "They get" level for everyone ticked, people to tick (paired, invited, not invited), one
// button whose title says what happens.
//
// SKELETON (workstream 0.3): names and signatures are final; the computed parts are stubs that tranche 1.7 fills, with
// `ShareSheetModelTests`.

/// Where a person you share with stands.
public enum SharePairing: String, Sendable, CaseIterable {
    /// Their share zone's participant has accepted: gets it straight away.
    case paired
    /// Invited, not yet accepted: gets it once they accept.
    case invited
    /// Never invited: gets an invite when the user shares.
    case notInvited
}

public struct ShareSheetModel: Equatable, Sendable {
    /// One row of People.
    public struct Person: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var pairing: SharePairing
        /// The level this person has for this target directly, if any.
        public var currentLevel: ShareLevel?
        /// A tag's or space's name when they have it through that rule (ticked, cannot be unticked here).
        public var viaRuleName: String?
        /// Their linked voice's colour slot (`SharePerson.linkedVoiceProfileID`), nil = grey.
        public var slot: Int?

        public init(id: UUID, name: String, pairing: SharePairing, currentLevel: ShareLevel? = nil,
                    viaRuleName: String? = nil, slot: Int? = nil) {
            self.id = id; self.name = name; self.pairing = pairing; self.currentLevel = currentLevel
            self.viaRuleName = viaRuleName; self.slot = slot
        }
    }

    /// What is shared ("Site handover with Karan", a tag's or space's name).
    public var targetTitle: String
    public var people: [Person]
    /// "They get": one level for everyone ticked.
    public var level: ShareLevel
    public var ticked: Set<UUID>

    public init(targetTitle: String, people: [Person], level: ShareLevel = .transcript, ticked: Set<UUID> = []) {
        self.targetTitle = targetTitle; self.people = people; self.level = level; self.ticked = ticked
    }

    /// The button's title: "Share", "Share with Sam", "Share with Sam and Priya", "Share with 3 people", "Update
    /// Sharing", "Stop Sharing".
    ///
    /// SKELETON: "Share" (tranche 1.7).
    public var buttonTitle: String { "Share" }

    /// The row's state line ("Paired · gets it straight away", "Has the transcript", …).
    ///
    /// SKELETON: empty (tranche 1.7).
    public func stateLine(for person: Person) -> String { "" }
}
