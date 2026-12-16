import Foundation
import TranscribeCore

// Filing a new recording into a space (decision 2, `spaces.md` "Filing a new recording"; board Spaces-How): the space
// of whoever spoke most among recognised people, never counting the user ("You"); a tie or nobody recognised → the
// device rule (a space whose rules list this device); else no space. A space set by hand is never changed by filing.
//
// SKELETON (workstream 0.3): names and signatures are final; `decide` is a stub that tranche 1.4 fills, with
// `SpaceFilingTests`.
public enum SpaceFiling {
    /// One speaker of the recording, as filing reads it.
    public struct Speaker: Equatable, Sendable {
        /// The saved voice, for a named or auto-labelled speaker; nil otherwise.
        public var profileID: UUID?
        public var label: SpeakerLabelState
        public var isDiscarded: Bool
        /// `RecordingSpeaker.totalSeconds`.
        public var seconds: Double
        /// The spaces the speaker's voice is in (`VoiceProfile.tagIDs` that are spaces).
        public var spaceIDs: Set<UUID>

        public init(profileID: UUID?, label: SpeakerLabelState, isDiscarded: Bool = false, seconds: Double,
                    spaceIDs: Set<UUID> = []) {
            self.profileID = profileID; self.label = label; self.isDiscarded = isDiscarded; self.seconds = seconds
            self.spaceIDs = spaceIDs
        }
    }

    /// Everything one decision reads.
    public struct Input: Equatable, Sendable {
        public var speakers: [Speaker]
        /// The user's own voice ("You", `isMe`), which never counts.
        public var meProfileID: UUID?
        /// This device's `LibraryDevice` id (uuidString), for the device rule.
        public var deviceID: String
        /// Every space, in space order, with its rules.
        public var spaces: [SpaceItem]
        /// `Recording.spaceSetByHand`: nothing changes when true.
        public var spaceSetByHand: Bool
        /// The recording's space now (a later run that finds nobody never moves it to no space).
        public var currentSpaceID: UUID?

        public init(speakers: [Speaker], meProfileID: UUID?, deviceID: String, spaces: [SpaceItem],
                    spaceSetByHand: Bool, currentSpaceID: UUID? = nil) {
            self.speakers = speakers; self.meProfileID = meProfileID; self.deviceID = deviceID; self.spaces = spaces
            self.spaceSetByHand = spaceSetByHand; self.currentSpaceID = currentSpaceID
        }
    }

    /// Why a space was chosen (the transcript's reason line, `SpaceCopy`).
    public enum Reason: Equatable, Sendable {
        /// The recognised person who spoke most is in the space.
        case person(profileID: UUID)
        /// The space's rules list this device.
        case device(deviceID: String)
    }

    /// What filing does: leave the recording as it is, or put it in a space.
    public enum Decision: Equatable, Sendable {
        case unchanged
        case file(spaceID: UUID, reason: Reason)
    }

    /// The decision for `input`. Pure.
    ///
    /// SKELETON: always `.unchanged` (tranche 1.4).
    public static func decide(_ input: Input) -> Decision {
        .unchanged
    }

    /// The space filing puts the recording in, or nil when it leaves it as it is.
    public static func space(for input: Input) -> UUID? {
        if case .file(let id, _) = decide(input) { return id }
        return nil
    }
}
