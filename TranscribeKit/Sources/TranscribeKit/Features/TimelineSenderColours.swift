import Foundation
import TranscribeCore

/// A shared copy's sender colour on the timeline (`home-timeline.md` "A shared copy's card": the sender's linked voice
/// colour when the person is linked to a voice, else slot 1). Pure; the views pass what they read from the store.
///
/// A sender is known only by an owner key and the name they send, so the voice is found by that name: first a person
/// the user shares with whose label is the sender's name and who is linked to a voice (`SharePerson.linkedVoiceProfileID`),
/// else a saved voice with that name (as People draws a sender's disc). Names are compared trimmed, ignoring case and
/// diacritics. Senders with no name, or no voice found, are left out (the row then uses slot 1).
public enum TimelineSenderColours {
    public struct Sender: Equatable, Sendable {
        public var ownerKey: String
        public var name: String
        public init(ownerKey: String, name: String) { self.ownerKey = ownerKey; self.name = name }
    }

    /// A person the user shares with who is linked to a voice.
    public struct LinkedPerson: Equatable, Sendable {
        public var label: String
        public var voiceID: UUID
        public init(label: String, voiceID: UUID) { self.label = label; self.voiceID = voiceID }
    }

    /// A saved voice: its id, name and colour slot.
    public struct Voice: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var colourSlot: Int
        public init(id: UUID, name: String, colourSlot: Int) { self.id = id; self.name = name; self.colourSlot = colourSlot }
    }

    /// The colour slot of each sender that has one, by owner key (`TimelineModel.sections(… senderSlots:)`). The first
    /// linked person and the first voice in the order given win a tie.
    public static func slots(senders: [Sender], people: [LinkedPerson], voices: [Voice]) -> [String: Int] {
        guard !senders.isEmpty, !voices.isEmpty else { return [:] }
        var slotByVoice: [UUID: Int] = [:]
        var voiceByName: [String: Int] = [:]
        for voice in voices {
            let slot = SpeakerSlots.wrapped(voice.colourSlot)
            if slotByVoice[voice.id] == nil { slotByVoice[voice.id] = slot }
            if let key = key(voice.name), voiceByName[key] == nil { voiceByName[key] = slot }
        }
        var linkedByName: [String: Int] = [:]
        for person in people {
            guard let key = key(person.label), linkedByName[key] == nil, let slot = slotByVoice[person.voiceID] else { continue }
            linkedByName[key] = slot
        }
        var out: [String: Int] = [:]
        for sender in senders where out[sender.ownerKey] == nil {
            guard let key = key(sender.name), let slot = linkedByName[key] ?? voiceByName[key] else { continue }
            out[sender.ownerKey] = slot
        }
        return out
    }

    /// The name as compared: trimmed, case and diacritics folded; nil when empty.
    static func key(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
