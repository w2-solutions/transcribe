import Foundation
import TranscribeCore

/// Building the share sheet's model from what the owner's side knows: the sharing index (people, active rules,
/// recordings' tags, tag names), each person's status and linked voice, and the recording's speakers.
public extension ShareSheetModel {
    /// What the sheet needs to know about a person that the index does not hold.
    struct PersonFacts: Equatable, Sendable {
        /// `ShareOwnerCoordinator.personStatus(personID:)`.
        public var status: SharePersonStatus
        /// When they accepted, from the share's participant (nothing records it yet: nil).
        public var acceptedOn: Date?
        /// `SharePerson.linkedVoiceProfileID`.
        public var voiceProfileID: UUID?
        /// That voice's colour slot (`VoiceProfile.colourSlot`).
        public var slot: Int?

        public init(status: SharePersonStatus = .notInvited, acceptedOn: Date? = nil, voiceProfileID: UUID? = nil,
                    slot: Int? = nil) {
            self.status = status; self.acceptedOn = acceptedOn; self.voiceProfileID = voiceProfileID; self.slot = slot
        }
    }

    /// The sheet for `target`, as the index holds it now.
    ///
    /// - A person's own rule on `target` is their current level (they start ticked).
    /// - For a recording, a rule on one of its tags, or on its space (`spaceID`: `Recording.spaceID`; a space is a
    ///   `Folder`, so its rule is a `.tag(spaceID)` rule), shares it too: that person shows "through" the rule with the
    ///   highest level (a tie goes to the space, then the tag first in display order). For a tag or a space target
    ///   no other rule counts.
    /// - `spaceName` is the space's name as the sheet says it ("Work"); without it the index's tag name is used.
    /// - `speakers` only count for a recording.
    static func make(index: SharingIndex, target: ShareTarget, title: String, spaceID: UUID? = nil,
                     spaceName: String? = nil, facts: [UUID: PersonFacts], speakers: [Speaker] = [],
                     contactInvites: Bool = false, canEdit: Bool = true) -> ShareSheetModel {
        var via: [UUID: ShareSheetVia] = [:]
        if case .recording(let recordingID) = target {
            let tagIDs = index.recordings[recordingID]?.tagIDs ?? []
            for rule in index.rules {
                guard case .tag(let tagID) = rule.target else { continue }
                let candidate: ShareSheetVia
                if let spaceID, tagID == spaceID {
                    let name = spaceName ?? index.tags[tagID]?.name ?? ""
                    candidate = ShareSheetVia(level: rule.level, name: name.trimmingCharacters(in: .whitespaces),
                                              target: rule.target, order: -1)
                } else if tagIDs.contains(tagID) {
                    let tag = index.tags[tagID]
                    let name = (tag?.name ?? "").trimmingCharacters(in: .whitespaces)
                    candidate = ShareSheetVia(level: rule.level, name: name, target: rule.target,
                                              order: tag?.order ?? Int.max)
                } else {
                    continue
                }
                if let held = via[rule.personID], !candidate.beats(held) { continue }
                via[rule.personID] = candidate
            }
        }
        let people: [Person] = index.people.map { p in
            let f = facts[p.id] ?? PersonFacts()
            let v = via[p.id]
            return Person(id: p.id, name: p.label, pairing: SharePairing(f.status),
                          currentLevel: index.ruleLevel(personID: p.id, target: target),
                          viaRuleName: v?.name, viaLevel: v?.level, viaTarget: v?.target, slot: f.slot,
                          voiceProfileID: f.voiceProfileID, acceptedOn: f.acceptedOn)
        }
        let isRecording: Bool
        if case .recording = target { isRecording = true } else { isRecording = false }
        return ShareSheetModel(targetTitle: title, people: people, speakers: isRecording ? speakers : [],
                               contactInvites: contactInvites, canEdit: canEdit)
    }

    /// Each person's status and linked voice, read from the owner's coordinator; `voiceSlots` maps a voice's id to its
    /// colour slot (`VoiceProfile.colourSlot`).
    @MainActor
    static func facts(owner: ShareOwnerCoordinator, voiceSlots: [UUID: Int]) -> [UUID: PersonFacts] {
        var out: [UUID: PersonFacts] = [:]
        for person in owner.people() {
            let voice = person.linkedVoiceProfileID
            out[person.id] = PersonFacts(status: owner.personStatus(personID: person.id), acceptedOn: nil,
                                         voiceProfileID: voice, slot: voice.flatMap { voiceSlots[$0] })
        }
        return out
    }

    /// The recording's named speakers (named or recognised, not discarded, with a saved voice) as the sheet takes
    /// them; the model leaves out the user and anyone linked to a person. `contactNames` maps a voice to its contact's
    /// full name, read live from Contacts (release 2; empty in release 1).
    @MainActor
    static func speakers(of recording: Recording, contactNames: [UUID: String] = [:]) -> [Speaker] {
        recording.sortedSpeakers.compactMap { s -> Speaker? in
            guard s.label == .named || s.label == .autoLabelled, !s.isDiscarded, let profile = s.profile else {
                return nil
            }
            return Speaker(voiceProfileID: profile.id, name: profile.name, slot: profile.colourSlot,
                           isMe: profile.isMe, contactName: contactNames[profile.id])
        }
    }
}

/// A tag's or space's rule that shares a recording with a person, while the sheet is built.
fileprivate struct ShareSheetVia {
    var level: ShareLevel
    var name: String
    var target: ShareTarget
    /// -1 for the recording's space, else the tag's display order.
    var order: Int

    /// The higher level wins; at the same level, the space, then the tag first in display order.
    func beats(_ other: ShareSheetVia) -> Bool {
        level != other.level ? level > other.level : order < other.order
    }
}
