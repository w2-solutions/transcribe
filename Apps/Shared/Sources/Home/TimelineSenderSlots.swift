import Foundation
import TranscribeCore
import TranscribeKit

extension TimelineSenderColours {
    /// Each sender's colour by owner key, for the rows of recordings shared with me (iPhone home and Search, the Mac's
    /// timeline): the voice of the person shared with under the sender's name, else a saved voice with that name; a
    /// sender with neither keeps slot 1 (`home-timeline.md` "A shared copy's card"). Reads the senders from
    /// `Sharing.store` and the people from the owner coordinator; `profiles` are the caller's `@Query` of voices.
    @MainActor
    static func slots(env: AppEnvironment, profiles: [VoiceProfile]) -> [String: Int] {
        slots(sections: env.sharedWithMe?.sections() ?? [], people: env.sync?.sharing?.people() ?? [],
              profiles: profiles)
    }

    /// The same from the values themselves.
    @MainActor
    static func slots(sections: [SharedSection], people: [SharePerson], profiles: [VoiceProfile]) -> [String: Int] {
        guard !sections.isEmpty else { return [:] }
        let senders: [Sender] = sections.map { Sender(ownerKey: $0.ownerKey, name: $0.name) }
        var linked: [LinkedPerson] = []
        for person in people {
            if let voiceID = person.linkedVoiceProfileID {
                linked.append(LinkedPerson(label: person.label, voiceID: voiceID))
            }
        }
        let voices: [Voice] = profiles.map { Voice(id: $0.id, name: $0.name, colourSlot: $0.colourSlot) }
        return slots(senders: senders, people: linked, voices: voices)
    }
}
