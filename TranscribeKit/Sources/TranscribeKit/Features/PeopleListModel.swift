import Foundation
import TranscribeCore

// People (redesign of 2026-12-16, `people.md` "People"; boards P-iPhone-People and P-Mac-People): the unnamed voices
// first (not discarded, 3 s or more, finished library recordings only, at most 5 then "Show all N"), then the saved
// voices ("You" first), then the people you share with and those who share with you (under All only).
//
// SKELETON (workstream 0.3): names and signatures are final; `content` is a stub that tranche 1.6 fills, with
// `PeopleListModelTests`.
public enum PeopleListModel {
    /// Unnamed rows shown before "Show all N".
    public static let unnamedLimit = 5
    /// The least speech an unnamed voice needs to be listed.
    public static let minimumSeconds: Double = 3

    /// An unnamed or suggested voice in one recording.
    public struct UnnamedVoice: Equatable, Sendable, Identifiable {
        public var recordingID: UUID
        public var key: SpeakerKey
        public var ordinal: Int
        public var slot: Int
        /// The suggestion's name ("Priya?" is drawn from it); nil for a plain unnamed voice.
        public var suggestedName: String?
        public var recordedAt: Date
        public var recordingDuration: TimeInterval
        public var seconds: Double
        public var spaceID: UUID?
        public var isDiscarded: Bool

        public var id: String { "\(recordingID.uuidString)-\(key)" }

        public init(recordingID: UUID, key: SpeakerKey, ordinal: Int, slot: Int, suggestedName: String? = nil,
                    recordedAt: Date, recordingDuration: TimeInterval, seconds: Double, spaceID: UUID? = nil,
                    isDiscarded: Bool = false) {
            self.recordingID = recordingID; self.key = key; self.ordinal = ordinal; self.slot = slot
            self.suggestedName = suggestedName; self.recordedAt = recordedAt
            self.recordingDuration = recordingDuration; self.seconds = seconds; self.spaceID = spaceID
            self.isDiscarded = isDiscarded
        }
    }

    /// A saved voice.
    public struct Person: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var slot: Int
        public var isMe: Bool
        public var recordingCount: Int
        public var needsResample: Bool
        /// The spaces the voice is in (`VoiceProfile.tagIDs` that are spaces).
        public var spaceIDs: Set<UUID>

        public init(id: UUID, name: String, slot: Int, isMe: Bool = false, recordingCount: Int = 0,
                    needsResample: Bool = false, spaceIDs: Set<UUID> = []) {
            self.id = id; self.name = name; self.slot = slot; self.isMe = isMe; self.recordingCount = recordingCount
            self.needsResample = needsResample; self.spaceIDs = spaceIDs
        }
    }

    /// What the list shows.
    public struct Content: Equatable, Sendable {
        /// At most `unnamedLimit` unless expanded.
        public var unnamed: [UnnamedVoice]
        /// Every listable unnamed voice ("Show all 12").
        public var unnamedTotal: Int
        public var voices: [Person]

        public init(unnamed: [UnnamedVoice] = [], unnamedTotal: Int = 0, voices: [Person] = []) {
            self.unnamed = unnamed; self.unnamedTotal = unnamedTotal; self.voices = voices
        }
    }

    /// The list for a space (nil = All). Pure.
    ///
    /// SKELETON: empty (tranche 1.6).
    public static func content(unnamed: [UnnamedVoice], people: [Person], spaceID: UUID?,
                               showAllUnnamed: Bool) -> Content {
        Content()
    }
}
