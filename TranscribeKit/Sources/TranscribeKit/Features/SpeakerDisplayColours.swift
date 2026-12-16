import Foundation
import TranscribeCore

public extension TranscribeSchemaV11.RecordingSpeaker {
    /// What `SpeakerColours` needs of the speaker: its own slot, and its person's slot when it is named or
    /// auto-labelled.
    var colourInput: SpeakerColourInput {
        let labelled = label == .named || label == .autoLabelled
        return SpeakerColourInput(key: key, ordinal: ordinal, ownSlot: colourSlot,
                                  profileSlot: labelled ? profile?.colourSlot : nil)
    }

    /// The slot the speaker is drawn in on its own (its person's colour when named or auto-labelled, else its own).
    /// Inside a recording use `Recording.displaySlots`, which also keeps unnamed speakers off named people's colours.
    var displaySlot: Int { SpeakerColours.displaySlot(ownSlot: colourSlot, profileSlot: colourInput.profileSlot) }
}

public extension TranscribeSchemaV11.Recording {
    /// The slot each speaker is drawn in (redesign round 2, D4; `SpeakerColours.displaySlots`): a named or
    /// auto-labelled speaker in its person's colour, an unnamed one in its own slot unless that is a named person's
    /// colour in this recording. Every feature model that hands a slot to the UI uses this; nothing is written.
    var displaySlots: [SpeakerKey: Int] { SpeakerColours.displaySlots(speakers.map(\.colourInput)) }
}
