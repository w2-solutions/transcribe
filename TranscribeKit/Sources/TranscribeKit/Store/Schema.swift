import Foundation
import SwiftData
import TranscribeCore

public enum TranscribeSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?
        @Relationship(deleteRule: .cascade, inverse: \RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .nullify, inverse: \RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }
}

public enum TranscribeSchemaV2: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV2.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV2.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV2.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV2.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV2.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }
}

public enum TranscribeSchemaV3: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV3.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV3.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV3.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV3.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV3.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?

        public init() { self.key = "default"; self.zoneReady = false }
    }
}

/// V3 plus voice sample group labels: a new entity, `VoiceGroupLabel`, and `VoiceProfile.groupLabels`. No existing
/// model gains a stored field, so no sync group hash changes and the V3 → V4 upgrade re-sends nothing.
/// Frozen (0.3.3 stores): never edit it.
public enum TranscribeSchemaV4: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV4.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV4.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV4.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV4.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV4.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV4.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Local to this device for now: sync
    /// ignores this entity (it has no `SyncRecordType`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }
}

/// V4 plus which stream each speaker was heard on (Mac audio, decision D1): `RecordingSpeaker.captureSource`
/// (nil = the microphone, as in every recording before V5). Nothing else changes, so the V4 → V5 upgrade is
/// lightweight. The field is new, so a speaker's sync hashes stay as they were while it is nil.
public enum TranscribeSchemaV5: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV5.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV5.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV5.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV5.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV5.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV5.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }
}

/// V5 plus tags (folders become tags, option B): `Recording.tagIDs` (nil = not written on this device; the recording's
/// tags are then its `folder`). The `Folder` entity is the tag, unchanged, and `Recording.folder` stays as the primary
/// tag, so builds before V6 keep seeing each recording in one folder. Nothing else changes, so the V5 → V6 upgrade is
/// lightweight and writes nothing: every recording's tags are derived from its folder until a tag is written. The
/// field is new, so a recording's sync hashes stay as they were while it is nil.
public enum TranscribeSchemaV6: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV6.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV6.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV6.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV6.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV6.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV6.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }
}

/// V6 plus the dictation word list (`DictationWord`): the words Mac dictation is steered toward, each with the
/// misheard forms learned from the user's fixes, and one optional field on the account row,
/// `SyncAccountState.dictationWordsReplayed` (nil after the upgrade). Nothing else changes, so the V6 → V7 upgrade is
/// lightweight and changes no synced model's hashes. Frozen (0.4.2 and 0.4.3 stores): never edit it.
public enum TranscribeSchemaV7: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV7.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV7.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV7.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV7.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV7.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV7.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }
}

/// V7 plus summaries and devices: on `Recording` the synced `summaryData` and the local-only `autoTitle` and
/// `summaryDeclinedHere`; on the account row `catchUpsDone`; and the new model `LibraryDevice`. Every addition is
/// optional or a new entity, so the V7 → V8 upgrade is lightweight and changes no synced field's value. Frozen (the
/// summaries release, `summaries.md` "Release point"): never edit it.
public enum TranscribeSchemaV8: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV8.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV8.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV8.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV8.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV8.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV8.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`. nil in a row
        /// upgraded from V7 (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }
}

/// V8 plus sharing (`sharing.md`): three new synced models, `SharePerson`, `ShareRule` and `ReceivedSummary`. Nothing
/// else changes, so the V8 → V9 upgrade is lightweight and changes no synced model's hashes.
public enum TranscribeSchemaV9: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(9, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self,
         SharePerson.self, ShareRule.self, ReceivedSummary.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV9.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV9.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV9.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV9.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV9.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV9.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`, and from V9
        /// `"sharing.v9"`. nil in a row upgraded from V7 (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }

    /// A person the owner shares with (V9, `sharing.md`): `label` is the name only the owner sees, `senderName` the
    /// owner's name as that person sees it. Synced as record type `SharePerson` (`shp.<UUID>`). Rules name it by plain
    /// id (`ShareRule.personID`), never by link.
    @Model public final class SharePerson {
        @Attribute(.unique) public var id: UUID
        public var label: String = ""                // trimmed, 1…40 characters
        public var senderName: String = ""           // trimmed, 1…40 characters
        public var createdAt: Date

        public init(id: UUID = UUID(), label: String, senderName: String, createdAt: Date) {
            self.id = id; self.label = label; self.senderName = senderName; self.createdAt = createdAt
        }
    }

    /// One share (V9): person `personID` gets recording or tag `targetID` at `levelRaw`. Plain ids, never links: a rule
    /// whose person, tag or recording is missing is inactive here and never cleared on the server. Duplicates are
    /// allowed; the highest level of a (person, target) wins. `tagNameKey` is the tag's `Folder.nameKey`, kept current; a
    /// rule never resolves by it (a merge by a build that knows no rules is settled when the loser's delete arrives,
    /// `LibraryStore.settleShareRules(ofRemovedTag:)`). Synced as record type `ShareRule`
    /// (`shr.<UUID>`, a random id).
    @Model public final class ShareRule {
        @Attribute(.unique) public var id: UUID
        public var personID: UUID
        public var targetKindRaw: String = ""        // ShareTarget.Kind: "tag" | "recording"
        public var targetID: UUID
        public var tagNameKey: String?
        public var levelRaw: String = ""             // ShareLevel: "summary" | "transcript" | "audio"
        public var createdAt: Date

        public init(id: UUID = UUID(), personID: UUID, targetKindRaw: String, targetID: UUID, tagNameKey: String?,
                    levelRaw: String, createdAt: Date) {
            self.id = id; self.personID = personID; self.targetKindRaw = targetKindRaw; self.targetID = targetID
            self.tagNameKey = tagNameKey; self.levelRaw = levelRaw; self.createdAt = createdAt
        }
    }

    /// The recipient's own summary of a recording shared with them (V9): the user's own data, so it lives here and
    /// syncs across their devices, but it is not a `Recording`, so voice matching and processing never see it, and
    /// Claude access reads it only with its shared copy. `id` is derived from (`ownerKey`, `recordingID`)
    /// (`ReceivedSummaryID`), so the same summary made on two of the recipient's devices is one record and the first in
    /// iCloud is kept. Synced as record type `ReceivedSummary` (`rsm.<UUID>`).
    @Model public final class ReceivedSummary {
        @Attribute(.unique) public var id: UUID
        public var ownerKey: String = ""             // SHA-256 hex of the owner's user record name
        public var recordingID: UUID
        public var summaryData: Data = Data()        // RecordingSummary JSON (V8 format), exactly as written or received
        public var madeAt: Date

        public init(id: UUID, ownerKey: String, recordingID: UUID, summaryData: Data, madeAt: Date) {
            self.id = id; self.ownerKey = ownerKey; self.recordingID = recordingID; self.summaryData = summaryData
            self.madeAt = madeAt
        }
    }
}

/// V9 plus model providers (`model-providers.md`): `LibraryDevice` gains `modelsData` and `choicesData` (synced as the
/// `Device` fields `models` and `choices`) and `choicesAccount` (local only). Nothing else changes, so the V9 → V10
/// upgrade is lightweight, and since the new synced fields are `SyncSchema.addedFields` (nil hashes as missing) it
/// changes no synced model's hashes.
public enum TranscribeSchemaV10: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(10, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self,
         SharePerson.self, ShareRule.self, ReceivedSummary.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV10.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV10.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV10.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV10.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV10.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV10.Recording.folder)
        public var recordings: [Recording] = []
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`, from V9
        /// `"sharing.v9"`, and from V10 `"devices.v10"`. nil in a row upgraded from V7 (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    /// V10 adds the models the device reports and its copy of the shared choices (`model-providers.md`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date
        /// V10: the device's report (`DeviceReport` JSON: its model rows, automatic summaries, away, name, job), stored
        /// exactly as written or received. Synced as the `Device` field `models`. nil = none yet (a V9 device).
        public var modelsData: Data?
        /// V10: this device's copy of the shared choices (`SharedChoices` JSON: the list, removal marks and prompt),
        /// stored exactly as written or received. Synced as the `Device` field `choices`. nil = none yet.
        public var choicesData: Data?
        /// V10, local only (never synced): the account hash (`SyncAccountState.accountHash`) this row's
        /// `choicesData` belongs to; nil when it was edited with sync off. This device's copy counts, and its
        /// `choices` field is sent, only while it equals the current account's hash. Never cleared because the
        /// account changed.
        public var choicesAccount: String?

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }

    /// A person the owner shares with (V9, `sharing.md`): `label` is the name only the owner sees, `senderName` the
    /// owner's name as that person sees it. Synced as record type `SharePerson` (`shp.<UUID>`). Rules name it by plain
    /// id (`ShareRule.personID`), never by link.
    @Model public final class SharePerson {
        @Attribute(.unique) public var id: UUID
        public var label: String = ""                // trimmed, 1…40 characters
        public var senderName: String = ""           // trimmed, 1…40 characters
        public var createdAt: Date

        public init(id: UUID = UUID(), label: String, senderName: String, createdAt: Date) {
            self.id = id; self.label = label; self.senderName = senderName; self.createdAt = createdAt
        }
    }

    /// One share (V9): person `personID` gets recording or tag `targetID` at `levelRaw`. Plain ids, never links: a rule
    /// whose person, tag or recording is missing is inactive here and never cleared on the server. Duplicates are
    /// allowed; the highest level of a (person, target) wins. `tagNameKey` is the tag's `Folder.nameKey`, kept current; a
    /// rule never resolves by it (a merge by a build that knows no rules is settled when the loser's delete arrives,
    /// `LibraryStore.settleShareRules(ofRemovedTag:)`). Synced as record type `ShareRule`
    /// (`shr.<UUID>`, a random id).
    @Model public final class ShareRule {
        @Attribute(.unique) public var id: UUID
        public var personID: UUID
        public var targetKindRaw: String = ""        // ShareTarget.Kind: "tag" | "recording"
        public var targetID: UUID
        public var tagNameKey: String?
        public var levelRaw: String = ""             // ShareLevel: "summary" | "transcript" | "audio"
        public var createdAt: Date

        public init(id: UUID = UUID(), personID: UUID, targetKindRaw: String, targetID: UUID, tagNameKey: String?,
                    levelRaw: String, createdAt: Date) {
            self.id = id; self.personID = personID; self.targetKindRaw = targetKindRaw; self.targetID = targetID
            self.tagNameKey = tagNameKey; self.levelRaw = levelRaw; self.createdAt = createdAt
        }
    }

    /// The recipient's own summary of a recording shared with them (V9): the user's own data, so it lives here and
    /// syncs across their devices, but it is not a `Recording`, so voice matching and processing never see it, and
    /// Claude access reads it only with its shared copy. `id` is derived from (`ownerKey`, `recordingID`)
    /// (`ReceivedSummaryID`), so the same summary made on two of the recipient's devices is one record and the first in
    /// iCloud is kept. Synced as record type `ReceivedSummary` (`rsm.<UUID>`).
    @Model public final class ReceivedSummary {
        @Attribute(.unique) public var id: UUID
        public var ownerKey: String = ""             // SHA-256 hex of the owner's user record name
        public var recordingID: UUID
        public var summaryData: Data = Data()        // RecordingSummary JSON (V8 format), exactly as written or received
        public var madeAt: Date

        public init(id: UUID, ownerKey: String, recordingID: UUID, summaryData: Data, madeAt: Date) {
            self.id = id; self.ownerKey = ownerKey; self.recordingID = recordingID; self.summaryData = summaryData
            self.madeAt = madeAt
        }
    }
}

/// V10 plus tags on voices (`voice-tags.md`): `VoiceProfile` gains `tagIDs` (synced as the `VoiceProfile` field
/// `tagIDs`). The redesign then adds, before V11 ships (`schema-v11.md`): spaces (`Folder.kindRaw`, `spaceOrder`,
/// `spaceRulesData`; `Recording.spaceID`, `spaceSetByHand`), Discard Voice (`RecordingSpeaker.discardedAt`), a person
/// you share with joined to their voice (`SharePerson.voiceProfileID`) and, local only, a voice's Apple Contacts link
/// (`VoiceProfile.contactIdentifier`). Every new field is optional, so the V10 → V11 upgrade is lightweight, and every
/// new synced field is a `SyncSchema.addedFields` entry (nil hashes as missing), so it changes no synced model's hashes.
public enum TranscribeSchemaV11: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(11, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self,
         SharePerson.self, ShareRule.self, ReceivedSummary.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV11.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?
        /// The one space the recording is in (V11, `schema-v11.md`): the id of a `Folder` whose kind is `.space`, never
        /// also in `tagIDs`. nil = in no space. Synced as the `Recording` field `spaceID` (with `spaceSetByHand`, the
        /// `space` group); write both through `setSpace(_:byHand:)`, so a recording taken out of a space syncs as a clear.
        /// An id whose space has not arrived (or was deleted) reads as no space.
        public var spaceID: UUID?
        /// V11: true once the user chose the recording's space (or chose no space); filing never changes such a
        /// recording. false = filed by the app. nil = never written (every recording from before V11). Synced as the
        /// `Recording` field `spaceSetByHand`.
        public var spaceSetByHand: Bool?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)
        /// V11 (`schema-v11.md`), Discard Voice: when the user discarded this voice (it keeps "Speaker N", nothing is
        /// learned from it and it is never asked about again). nil = never discarded; `discardUndone` (1970) = a discard
        /// that was undone, kept as a value so the undo syncs. Read `isDiscarded`, never `discardedAt != nil`. Synced as
        /// the `Speaker` field `discardedAt`.
        public var discardedAt: Date?

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV11.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV11.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV11.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV11.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []
        /// The voice's tags (V11, `voice-tags.md`): ids of `Folder` rows, the same tags recordings use, sorted by
        /// `uuidString` and unique. nil = never written (every voice from before V11, and a new one): no tags. `[]` is
        /// a real "no tags" (the last one removed). Ids whose tag has not arrived (or was deleted) are kept and skipped
        /// when resolved. Tags never affect matching.
        public var tagIDs: [UUID]?
        /// V11, LOCAL ONLY (`schema-v11.md`): the Apple Contacts `CNContact.identifier` this person is linked to on this
        /// device. The contact's details are read live and never stored. Never synced, never in a CloudKit record, and
        /// changing it never queues a sync (`RecordProjector` does not project it). Contact identifiers differ per device.
        public var contactIdentifier: String?

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV11.Recording.folder)
        public var recordings: [Recording] = []
        /// V11 (`schema-v11.md`): what the tag is, `TagKind` raw ("tag" or "space"); nil = an ordinary tag (every tag from
        /// before V11). Read and write `kind`. Synced as the `Folder` field `kind`.
        public var kindRaw: String?
        /// V11: the space's place in the space switcher (spaces only; ignored for a tag). nil = not ordered yet. Synced
        /// as the `Folder` field `spaceOrder`.
        public var spaceOrder: Int?
        /// V11: the space's rules, `SpaceRules` JSON (`SpaceRules.encoded()`); nil = the defaults. Read and write
        /// `spaceRules`. Synced as the `Folder` field `spaceRules`.
        public var spaceRulesData: Data?
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`, from V9
        /// `"sharing.v9"`, from V10 `"devices.v10"`, and from V11 `"profiles.v11"`. nil in a row upgraded from V7
        /// (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    /// V10 adds the models the device reports and its copy of the shared choices (`model-providers.md`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date
        /// V10: the device's report (`DeviceReport` JSON: its model rows, automatic summaries, away, name, job), stored
        /// exactly as written or received. Synced as the `Device` field `models`. nil = none yet (a V9 device).
        public var modelsData: Data?
        /// V10: this device's copy of the shared choices (`SharedChoices` JSON: the list, removal marks and prompt),
        /// stored exactly as written or received. Synced as the `Device` field `choices`. nil = none yet.
        public var choicesData: Data?
        /// V10, local only (never synced): the account hash (`SyncAccountState.accountHash`) this row's
        /// `choicesData` belongs to; nil when it was edited with sync off. This device's copy counts, and its
        /// `choices` field is sent, only while it equals the current account's hash. Never cleared because the
        /// account changed.
        public var choicesAccount: String?

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }

    /// A person the owner shares with (V9, `sharing.md`): `label` is the name only the owner sees, `senderName` the
    /// owner's name as that person sees it. Synced as record type `SharePerson` (`shp.<UUID>`). Rules name it by plain
    /// id (`ShareRule.personID`), never by link.
    @Model public final class SharePerson {
        @Attribute(.unique) public var id: UUID
        public var label: String = ""                // trimmed, 1…40 characters
        public var senderName: String = ""           // trimmed, 1…40 characters
        public var createdAt: Date
        /// V11 (`schema-v11.md`): the saved voice (`VoiceProfile.id`) this person is, joining them to their voice in
        /// People. A plain id, never a link. nil = never linked; `SharePerson.unlinkedVoice` (all zeros) = unlinked after
        /// a link, kept as a value so the unlink syncs. Read and write `linkedVoiceProfileID`. Synced as the
        /// `SharePerson` field `voiceProfileID`.
        public var voiceProfileID: UUID?

        public init(id: UUID = UUID(), label: String, senderName: String, createdAt: Date) {
            self.id = id; self.label = label; self.senderName = senderName; self.createdAt = createdAt
        }
    }

    /// One share (V9): person `personID` gets recording or tag `targetID` at `levelRaw`. Plain ids, never links: a rule
    /// whose person, tag or recording is missing is inactive here and never cleared on the server. Duplicates are
    /// allowed; the highest level of a (person, target) wins. `tagNameKey` is the tag's `Folder.nameKey`, kept current; a
    /// rule never resolves by it (a merge by a build that knows no rules is settled when the loser's delete arrives,
    /// `LibraryStore.settleShareRules(ofRemovedTag:)`). Synced as record type `ShareRule`
    /// (`shr.<UUID>`, a random id).
    @Model public final class ShareRule {
        @Attribute(.unique) public var id: UUID
        public var personID: UUID
        public var targetKindRaw: String = ""        // ShareTarget.Kind: "tag" | "recording"
        public var targetID: UUID
        public var tagNameKey: String?
        public var levelRaw: String = ""             // ShareLevel: "summary" | "transcript" | "audio"
        public var createdAt: Date

        public init(id: UUID = UUID(), personID: UUID, targetKindRaw: String, targetID: UUID, tagNameKey: String?,
                    levelRaw: String, createdAt: Date) {
            self.id = id; self.personID = personID; self.targetKindRaw = targetKindRaw; self.targetID = targetID
            self.tagNameKey = tagNameKey; self.levelRaw = levelRaw; self.createdAt = createdAt
        }
    }

    /// The recipient's own summary of a recording shared with them (V9): the user's own data, so it lives here and
    /// syncs across their devices, but it is not a `Recording`, so voice matching and processing never see it, and
    /// Claude access reads it only with its shared copy. `id` is derived from (`ownerKey`, `recordingID`)
    /// (`ReceivedSummaryID`), so the same summary made on two of the recipient's devices is one record and the first in
    /// iCloud is kept. Synced as record type `ReceivedSummary` (`rsm.<UUID>`).
    @Model public final class ReceivedSummary {
        @Attribute(.unique) public var id: UUID
        public var ownerKey: String = ""             // SHA-256 hex of the owner's user record name
        public var recordingID: UUID
        public var summaryData: Data = Data()        // RecordingSummary JSON (V8 format), exactly as written or received
        public var madeAt: Date

        public init(id: UUID, ownerKey: String, recordingID: UUID, summaryData: Data, madeAt: Date) {
            self.id = id; self.ownerKey = ownerKey; self.recordingID = recordingID; self.summaryData = summaryData
            self.madeAt = madeAt
        }
    }
}

/// V12 (2026-12-18, `contact-sync.md`): V11 plus `VoiceProfile.contactKeys`, the synced fingerprints of a voice's
/// linked contact. A lightweight V11 → V12 stage; nothing else changes. `TranscribeSchemaV11` is frozen.
public enum TranscribeSchemaV12: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(12, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self,
         SharePerson.self, ShareRule.self, ReceivedSummary.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV12.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?
        /// The one space the recording is in (V11, `schema-v11.md`): the id of a `Folder` whose kind is `.space`, never
        /// also in `tagIDs`. nil = in no space. Synced as the `Recording` field `spaceID` (with `spaceSetByHand`, the
        /// `space` group); write both through `setSpace(_:byHand:)`, so a recording taken out of a space syncs as a clear.
        /// An id whose space has not arrived (or was deleted) reads as no space.
        public var spaceID: UUID?
        /// V11: true once the user chose the recording's space (or chose no space); filing never changes such a
        /// recording. false = filed by the app. nil = never written (every recording from before V11). Synced as the
        /// `Recording` field `spaceSetByHand`.
        public var spaceSetByHand: Bool?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)
        /// V11 (`schema-v11.md`), Discard Voice: when the user discarded this voice (it keeps "Speaker N", nothing is
        /// learned from it and it is never asked about again). nil = never discarded; `discardUndone` (1970) = a discard
        /// that was undone, kept as a value so the undo syncs. Read `isDiscarded`, never `discardedAt != nil`. Synced as
        /// the `Speaker` field `discardedAt`.
        public var discardedAt: Date?

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV12.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV12.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV12.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV12.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []
        /// The voice's tags (V11, `voice-tags.md`): ids of `Folder` rows, the same tags recordings use, sorted by
        /// `uuidString` and unique. nil = never written (every voice from before V11, and a new one): no tags. `[]` is
        /// a real "no tags" (the last one removed). Ids whose tag has not arrived (or was deleted) are kept and skipped
        /// when resolved. Tags never affect matching.
        public var tagIDs: [UUID]?
        /// V11, LOCAL ONLY (`schema-v11.md`): the Apple Contacts `CNContact.identifier` this person is linked to on this
        /// device. The contact's details are read live and never stored. Never synced, never in a CloudKit record, and
        /// changing it never queues a sync (`RecordProjector` does not project it). Contact identifiers differ per device.
        public var contactIdentifier: String?
        /// V12 (2026-12-18, `contact-sync.md`): fingerprints of the contact this voice is linked to (`ContactKeys`:
        /// salted SHA-256 of each email address and phone number, or of the full name when it has neither), so the
        /// user's other devices can find the same person in their own Contacts. Synced (the profile's `contact` group,
        /// encrypted); never a readable detail. nil = never written (every voice before V12, and one never linked on a
        /// device that syncs it); `[]` = unlinked after a link (sent as `SyncSchema.noTagsMarker`). Only Link and
        /// Unlink write it, never a read of Contacts, so two devices whose copies of a contact differ never undo each
        /// other.
        public var contactKeys: [String]?

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV12.Recording.folder)
        public var recordings: [Recording] = []
        /// V11 (`schema-v11.md`): what the tag is, `TagKind` raw ("tag" or "space"); nil = an ordinary tag (every tag from
        /// before V11). Read and write `kind`. Synced as the `Folder` field `kind`.
        public var kindRaw: String?
        /// V11: the space's place in the space switcher (spaces only; ignored for a tag). nil = not ordered yet. Synced
        /// as the `Folder` field `spaceOrder`.
        public var spaceOrder: Int?
        /// V11: the space's rules, `SpaceRules` JSON (`SpaceRules.encoded()`); nil = the defaults. Read and write
        /// `spaceRules`. Synced as the `Folder` field `spaceRules`.
        public var spaceRulesData: Data?
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`, from V9
        /// `"sharing.v9"`, from V10 `"devices.v10"`, from V11 `"profiles.v11"`, and from V12 `"profiles.v12"`. nil in a row upgraded from V7
        /// (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    /// V10 adds the models the device reports and its copy of the shared choices (`model-providers.md`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date
        /// V10: the device's report (`DeviceReport` JSON: its model rows, automatic summaries, away, name, job), stored
        /// exactly as written or received. Synced as the `Device` field `models`. nil = none yet (a V9 device).
        public var modelsData: Data?
        /// V10: this device's copy of the shared choices (`SharedChoices` JSON: the list, removal marks and prompt),
        /// stored exactly as written or received. Synced as the `Device` field `choices`. nil = none yet.
        public var choicesData: Data?
        /// V10, local only (never synced): the account hash (`SyncAccountState.accountHash`) this row's
        /// `choicesData` belongs to; nil when it was edited with sync off. This device's copy counts, and its
        /// `choices` field is sent, only while it equals the current account's hash. Never cleared because the
        /// account changed.
        public var choicesAccount: String?

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }

    /// A person the owner shares with (V9, `sharing.md`): `label` is the name only the owner sees, `senderName` the
    /// owner's name as that person sees it. Synced as record type `SharePerson` (`shp.<UUID>`). Rules name it by plain
    /// id (`ShareRule.personID`), never by link.
    @Model public final class SharePerson {
        @Attribute(.unique) public var id: UUID
        public var label: String = ""                // trimmed, 1…40 characters
        public var senderName: String = ""           // trimmed, 1…40 characters
        public var createdAt: Date
        /// V11 (`schema-v11.md`): the saved voice (`VoiceProfile.id`) this person is, joining them to their voice in
        /// People. A plain id, never a link. nil = never linked; `SharePerson.unlinkedVoice` (all zeros) = unlinked after
        /// a link, kept as a value so the unlink syncs. Read and write `linkedVoiceProfileID`. Synced as the
        /// `SharePerson` field `voiceProfileID`.
        public var voiceProfileID: UUID?

        public init(id: UUID = UUID(), label: String, senderName: String, createdAt: Date) {
            self.id = id; self.label = label; self.senderName = senderName; self.createdAt = createdAt
        }
    }

    /// One share (V9): person `personID` gets recording or tag `targetID` at `levelRaw`. Plain ids, never links: a rule
    /// whose person, tag or recording is missing is inactive here and never cleared on the server. Duplicates are
    /// allowed; the highest level of a (person, target) wins. `tagNameKey` is the tag's `Folder.nameKey`, kept current; a
    /// rule never resolves by it (a merge by a build that knows no rules is settled when the loser's delete arrives,
    /// `LibraryStore.settleShareRules(ofRemovedTag:)`). Synced as record type `ShareRule`
    /// (`shr.<UUID>`, a random id).
    @Model public final class ShareRule {
        @Attribute(.unique) public var id: UUID
        public var personID: UUID
        public var targetKindRaw: String = ""        // ShareTarget.Kind: "tag" | "recording"
        public var targetID: UUID
        public var tagNameKey: String?
        public var levelRaw: String = ""             // ShareLevel: "summary" | "transcript" | "audio"
        public var createdAt: Date

        public init(id: UUID = UUID(), personID: UUID, targetKindRaw: String, targetID: UUID, tagNameKey: String?,
                    levelRaw: String, createdAt: Date) {
            self.id = id; self.personID = personID; self.targetKindRaw = targetKindRaw; self.targetID = targetID
            self.tagNameKey = tagNameKey; self.levelRaw = levelRaw; self.createdAt = createdAt
        }
    }

    /// The recipient's own summary of a recording shared with them (V9): the user's own data, so it lives here and
    /// syncs across their devices, but it is not a `Recording`, so voice matching and processing never see it, and
    /// Claude access reads it only with its shared copy. `id` is derived from (`ownerKey`, `recordingID`)
    /// (`ReceivedSummaryID`), so the same summary made on two of the recipient's devices is one record and the first in
    /// iCloud is kept. Synced as record type `ReceivedSummary` (`rsm.<UUID>`).
    @Model public final class ReceivedSummary {
        @Attribute(.unique) public var id: UUID
        public var ownerKey: String = ""             // SHA-256 hex of the owner's user record name
        public var recordingID: UUID
        public var summaryData: Data = Data()        // RecordingSummary JSON (V8 format), exactly as written or received
        public var madeAt: Date

        public init(id: UUID, ownerKey: String, recordingID: UUID, summaryData: Data, madeAt: Date) {
            self.id = id; self.ownerKey = ownerKey; self.recordingID = recordingID; self.summaryData = summaryData
            self.madeAt = madeAt
        }
    }
}

/// V13 (2026-12-18, `tag-sections.md`): V12 plus `Recording.sectionsData` (the recording's sections) and
/// `Folder.descriptionData` (a tag's description). A lightweight V12 → V13 stage; nothing else changes.
/// `TranscribeSchemaV12` is frozen.
public enum TranscribeSchemaV13: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(13, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Recording.self, RecordingSpeaker.self, VoiceProfile.self, VoiceSample.self, Folder.self, VoiceNegative.self,
         SyncRecordState.self, SyncAccountState.self, VoiceGroupLabel.self, DictationWord.self, LibraryDevice.self,
         SharePerson.self, ShareRule.self, ReceivedSummary.self]
    }

    @Model public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var title: String?                 // nil → DisplayFormat.cardDate(createdAt)
        public var duration: Double
        public var audioFileName: String          // relative to AppPaths.audioDirectory ("<id>.wav")
        public var sourceRaw: String              // RecordingSource
        public var stageRaw: Int                  // RecordingStage
        public var queueReasonRaw: String?        // QueueReason
        public var failureMessage: String?
        public var attemptCount: Int
        public var isFavourite: Bool
        public var hasUnseenResult: Bool          // "Voices recognised" pill on the card
        public var noSpeech: Bool
        public var languageRaw: String?           // nil = automatic, else ISO code
        public var marks: [Double]
        public var peaks: [Float]                 // ≤ 200 bins, 0…1
        public var previewText: String            // first ~200 chars of the transcript
        public var searchText: String             // lowercased title + transcript + speaker names
        public var transcriptData: Data?          // TranscriptDocument JSON
        public var asrModelID: String?
        public var embeddingModelKey: String?
        public var folder: Folder?                // the primary tag: the legacy single-folder link pre-V6 builds read
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV13.RecordingSpeaker.recording)
        public var speakers: [RecordingSpeaker] = []
        public var movedSpeakerTracesData: Data?  // [MovedSpeakerTrace] JSON: traces of speakers "Same as" removed
        public var captureChannel: String?        // CaptureChannel of the device that captured or imported it (§6)
        public var captureDetailJSON: String?     // CaptureDetail JSON (hardware model and input route; log-only)
        /// The recording's tags (`Folder` ids), sorted and unique (V6). nil = never written on this device: the tags are
        /// then derived from `folder` (every pre-V6 recording), so folders read as tags without writing anything on
        /// upgrade. `[]` is a real "no tags". Ids whose tag has not arrived (or was deleted) are kept and skipped when
        /// resolved.
        public var tagIDs: [UUID]?
        /// The recording's summary (V8): one `RecordingSummary` JSON value (summary, automatic title and provenance),
        /// stored exactly as made or received. Synced as the `Recording` field `summary`. nil = none yet.
        public var summaryData: Data?
        /// Local cache of the summary's `title` (V8), written in the same save as `summaryData`; never synced. Shown
        /// while `title` is nil.
        public var autoTitle: String?
        /// Local only (V8): why this device's own model declined to summarise the recording, so it does not try again
        /// for the same inputs. nil = not declined here.
        public var summaryDeclinedHere: String?
        /// The one space the recording is in (V11, `schema-v11.md`): the id of a `Folder` whose kind is `.space`, never
        /// also in `tagIDs`. nil = in no space. Synced as the `Recording` field `spaceID` (with `spaceSetByHand`, the
        /// `space` group); write both through `setSpace(_:byHand:)`, so a recording taken out of a space syncs as a clear.
        /// An id whose space has not arrived (or was deleted) reads as no space.
        public var spaceID: UUID?
        /// V11: true once the user chose the recording's space (or chose no space); filing never changes such a
        /// recording. false = filed by the app. nil = never written (every recording from before V11). Synced as the
        /// `Recording` field `spaceSetByHand`.
        public var spaceSetByHand: Bool?
        /// V13 (`tag-sections.md`): the recording's sections, `RecordingSections` JSON (`RecordingSections.encoded()`);
        /// nil = no sections. Read and write `sections`. Synced as the `Recording` field `sections` (the `sections`
        /// group, encrypted). Never shared: a shared copy has no sections.
        public var sectionsData: Data?

        public init(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) {
            self.id = id; self.createdAt = createdAt; self.audioFileName = audioFileName
            self.sourceRaw = source.rawValue; self.stageRaw = RecordingStage.capturing.rawValue
            self.duration = 0; self.attemptCount = 0; self.isFavourite = false; self.hasUnseenResult = false
            self.noSpeech = false; self.marks = []; self.peaks = []; self.previewText = ""; self.searchText = ""
        }
    }

    @Model public final class RecordingSpeaker {
        @Attribute(.unique) public var id: UUID
        public var key: String                    // "S1"… / "U1"…
        public var ordinal: Int                   // "Speaker N"
        public var colourSlot: Int                // frozen per recording; see ColourAssigner
        public var cleanSeconds: Double
        public var totalSeconds: Double           // "spoke for"
        public var turnCount: Int
        public var vectorData: Data?              // VoiceVector.packed
        public var embeddingModelKey: String?
        public var labelRaw: String               // SpeakerLabelState
        public var profile: VoiceProfile?         // assigned person (autoLabelled / named)
        public var suggestedProfileID: UUID?      // when suggested
        public var nameSnapshot: String?          // name kept after Forget, or remember-off naming
        public var matchScore: Double?
        public var matchMargin: Double?
        public var rejectedProfileIDs: [UUID]
        public var recording: Recording?
        public var vectorCoherence: Double?      // span coherence of the speaker vector (§1.11); nil before V2 or on fallback
        public var matchTraceData: Data?          // MatchTrace JSON, written once by applyMatches
        public var captureSource: String?         // SpeakerSource raw value ("mic", "system", "mixed"); nil = mic (V5)
        /// V11 (`schema-v11.md`), Discard Voice: when the user discarded this voice (it keeps "Speaker N", nothing is
        /// learned from it and it is never asked about again). nil = never discarded; `discardUndone` (1970) = a discard
        /// that was undone, kept as a value so the undo syncs. Read `isDiscarded`, never `discardedAt != nil`. Synced as
        /// the `Speaker` field `discardedAt`.
        public var discardedAt: Date?

        public init(id: UUID = UUID(), key: String, ordinal: Int, colourSlot: Int) {
            self.id = id; self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot
            self.cleanSeconds = 0; self.totalSeconds = 0; self.turnCount = 0
            self.labelRaw = SpeakerLabelState.unnamed.rawValue; self.rejectedProfileIDs = []
        }
    }

    @Model public final class VoiceProfile {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var isMe: Bool
        public var colourSlot: Int
        public var createdAt: Date
        public var namedAt: Date
        public var autoLabel: Bool
        public var embeddingModelKey: String
        public var needsResample: Bool
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV13.VoiceSample.profile)
        public var samples: [VoiceSample] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV13.VoiceNegative.profile)
        public var negatives: [VoiceNegative] = []
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV13.RecordingSpeaker.profile)
        public var speakers: [RecordingSpeaker] = []
        @Relationship(deleteRule: .cascade, inverse: \TranscribeSchemaV13.VoiceGroupLabel.profile)
        public var groupLabels: [VoiceGroupLabel] = []
        /// The voice's tags (V11, `voice-tags.md`): ids of `Folder` rows, the same tags recordings use, sorted by
        /// `uuidString` and unique. nil = never written (every voice from before V11, and a new one): no tags. `[]` is
        /// a real "no tags" (the last one removed). Ids whose tag has not arrived (or was deleted) are kept and skipped
        /// when resolved. Tags never affect matching.
        public var tagIDs: [UUID]?
        /// V11, LOCAL ONLY (`schema-v11.md`): the Apple Contacts `CNContact.identifier` this person is linked to on this
        /// device. The contact's details are read live and never stored. Never synced, never in a CloudKit record, and
        /// changing it never queues a sync (`RecordProjector` does not project it). Contact identifiers differ per device.
        public var contactIdentifier: String?
        /// V12 (2026-12-18, `contact-sync.md`): fingerprints of the contact this voice is linked to (`ContactKeys`:
        /// salted SHA-256 of each email address and phone number, or of the full name when it has neither), so the
        /// user's other devices can find the same person in their own Contacts. Synced (the profile's `contact` group,
        /// encrypted); never a readable detail. nil = never written (every voice before V12, and one never linked on a
        /// device that syncs it); `[]` = unlinked after a link (sent as `SyncSchema.noTagsMarker`). Only Link and
        /// Unlink write it, never a read of Contacts, so two devices whose copies of a contact differ never undo each
        /// other.
        public var contactKeys: [String]?

        public init(id: UUID = UUID(), name: String, colourSlot: Int, embeddingModelKey: String, now: Date) {
            self.id = id; self.name = name; self.isMe = false; self.colourSlot = colourSlot
            self.createdAt = now; self.namedAt = now; self.autoLabel = true
            self.embeddingModelKey = embeddingModelKey; self.needsResample = false
        }
    }

    @Model public final class VoiceSample {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data
        public var embeddingModelKey: String
        public var originRaw: String              // SampleOrigin
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?       // plain ids: deleting a recording keeps the vector
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id — lets a correction roll back
        public var clipStart: Double?
        public var clipEnd: Double?
        public var quote: String?
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel, never the device that clicked
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, origin: SampleOrigin,
                    addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.originRaw = origin.rawValue; self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// A tag (V6; a folder before it). The class keeps its name: renaming an entity is not a lightweight migration,
    /// and it is the synced `Folder` record type. `Tag` is its alias. `recordings` is the inverse of the primary-tag
    /// link only; a recording's full tag set is `Recording.tagIDs` (see `Recording.tagIDSet`).
    @Model public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \TranscribeSchemaV13.Recording.folder)
        public var recordings: [Recording] = []
        /// V11 (`schema-v11.md`): what the tag is, `TagKind` raw ("tag" or "space"); nil = an ordinary tag (every tag from
        /// before V11). Read and write `kind`. Synced as the `Folder` field `kind`.
        public var kindRaw: String?
        /// V11: the space's place in the space switcher (spaces only; ignored for a tag). nil = not ordered yet. Synced
        /// as the `Folder` field `spaceOrder`.
        public var spaceOrder: Int?
        /// V11: the space's rules, `SpaceRules` JSON (`SpaceRules.encoded()`); nil = the defaults. Read and write
        /// `spaceRules`. Synced as the `Folder` field `spaceRules`.
        public var spaceRulesData: Data?
        /// V13 (`tag-sections.md`): the tag's description, `TagDescription` JSON (text, written by hand or by AI, when);
        /// nil = none. Read and write `tagDescription`. Synced as the `Folder` field `description` (encrypted). Never
        /// shared.
        public var descriptionData: Data?
        public init(id: UUID = UUID(), name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    /// A voice the user said is not this person (§1.4). Same model key rules as `VoiceSample`.
    @Model public final class VoiceNegative {
        @Attribute(.unique) public var id: UUID
        public var vectorData: Data               // VoiceVector.packed
        public var embeddingModelKey: String
        public var addedAt: Date
        public var speechSeconds: Double
        public var sourceRecordingID: UUID?
        public var sourceSpeakerID: UUID?         // RecordingSpeaker.id the negative was taken from
        public var profile: VoiceProfile?
        public var captureChannel: String?        // the source recording's channel
        public var captureInput: String?          // the source recording's CaptureDetail.input (log-only)

        public init(id: UUID = UUID(), vector: VoiceVector, embeddingModelKey: String, addedAt: Date, speechSeconds: Double) {
            self.id = id; self.vectorData = vector.packed; self.embeddingModelKey = embeddingModelKey
            self.addedAt = addedAt; self.speechSeconds = speechSeconds
        }
    }

    /// Sync bookkeeping for one record (§6.2, decision D2). It lives in this store so that applying a remote change,
    /// recording its base hashes and saving the engine state happen in one `context.save()`.
    @Model public final class SyncRecordState {
        @Attribute(.unique) public var recordName: String   // "rec.<UUID>", "spk.", "vp.", "vs.", "vn.", "fd.", "vg.", "dw."
        public var typeRaw: String                           // SyncRecordType.rawValue
        public var entityID: UUID
        public var systemFields: Data?                       // CKRecord.encodeSystemFields; nil until the first server ack
        public var baseHashesJSON: Data                      // [group: hex sha256] as last agreed with the server; "{}" = never synced
        public var pendingRaw: Int                           // 0 none, 1 save, 2 delete, 3 parkedDelete (remote delete waiting for local processing)
        public var unresolvedLinksJSON: Data?                // [field: uuidString] links whose target has not arrived
        public var updatedAt: Date

        public init(recordName: String, type: SyncRecordType, entityID: UUID, now: Date) {
            self.recordName = recordName; self.typeRaw = type.rawValue; self.entityID = entityID
            self.baseHashesJSON = Data("{}".utf8); self.pendingRaw = 0; self.updatedAt = now
        }
    }

    /// The sync engine's account-wide state: one row, key "default".
    @Model public final class SyncAccountState {
        @Attribute(.unique) public var key: String          // always "default"
        public var accountHash: String?                     // sha256(userRecordID.recordName)
        public var engineState: Data?                       // CKSyncEngine.State.Serialization (opaque)
        public var zoneReady: Bool
        public var pausedReasonRaw: String?                 // SyncPauseReason
        public var lastFetchAt: Date?
        public var lastSendAt: Date?
        /// True once the change tokens are known to include `DictationWord` records: set when sync starts with no
        /// engine state (it fetches every record type) or after the one-off fetch of word records
        /// (`SyncCoordinator.replayDictationWordsIfNeeded`). nil in a row upgraded from V6, whose tokens an older
        /// build may have moved past word records it could not read.
        public var dictationWordsReplayed: Bool?
        /// One-off catch-ups already done for this account (V8): `"devices"`, `"recordingFields.v8"`, from V9
        /// `"sharing.v9"`, from V10 `"devices.v10"`, from V11 `"profiles.v11"`, and from V12 `"profiles.v12"`. nil in a row upgraded from V7
        /// (none done yet).
        public var catchUpsDone: [String]?

        public init() { self.key = "default"; self.zoneReady = false }
    }

    /// The user's name for one sound group of a voice's samples on one channel ("Close", "Far"). Groups are derived
    /// every time and never stored; a label finds its group through its anchor, the vectors of the group's members
    /// when the user last saved it (`GroupLabelResolver`). It never stores sample ids, which change on a profile
    /// merge, an eviction or a re-enrolment. Only user actions write a label. Synced as record type
    /// `VoiceGroupLabel` (`vg.<UUID>`).
    @Model public final class VoiceGroupLabel {
        @Attribute(.unique) public var id: UUID
        public var text: String = ""                 // trimmed, 1…40 characters
        public var createdAt: Date
        public var editedAt: Date                    // every user edit; a tie-break only
        public var embeddingModelKey: String = ""    // the profile's model when saved
        public var captureChannel: String = ""       // the group's channel; never changes
        public var anchorVectorData: Data = Data()   // VoiceVector.packed(members), members by id.uuidString
        public var anchorDimension: Int = 0          // the anchor vectors' dimension; 0 = no anchor
        public var profile: VoiceProfile?

        /// `anchors` are the group's member vectors in canonical order (by sample `id.uuidString`), all of one
        /// dimension, exactly as decoded for grouping (so `present` in the resolver can compare them bit for bit).
        public init(id: UUID = UUID(), text: String, createdAt: Date, embeddingModelKey: String, captureChannel: String,
                    anchors: [VoiceVector]) {
            self.id = id; self.text = text; self.createdAt = createdAt; self.editedAt = createdAt
            self.embeddingModelKey = embeddingModelKey; self.captureChannel = captureChannel
            self.anchorVectorData = VoiceVector.packed(anchors); self.anchorDimension = anchors.first?.dimension ?? 0
        }
    }

    /// One word of the dictation word list ("Niamh", "TestFlight"), which Mac dictation is steered toward. Its
    /// identity is `key`, the normalised spelling (`DictationWordRules.key`), and `id` is derived from that key
    /// (`DictationWordRules.id(forKey:)`), so the same word added on two devices is one record. `aliases` are the
    /// single heard words learned from the user's fixes ("Neve" fixed to "Niamh"), oldest first, and
    /// `aliasLearnedAt` holds when each was learned, index for index; read and write them only through
    /// `learnedAliases`. Synced as record type `DictationWord` (`dw.<UUID>`).
    @Model public final class DictationWord {
        @Attribute(.unique) public var id: UUID      // DictationWordRules.id(forKey: key)
        public var key: String = ""                  // trimmed, inner spaces collapsed, case-folded, NFC; diacritics kept
        public var text: String = ""                 // as written: trimmed, one line, 1…40 characters
        public var aliases: [String] = []            // heard forms, oldest first; at most 8; never the word's own key
        public var aliasLearnedAt: [Date] = []       // when each alias was learned, parallel to `aliases`
        public var createdAt: Date
        public var editedAt: Date                    // when `text` was written; the newer spelling wins a merge

        public init(id: UUID, key: String, text: String, now: Date) {
            self.id = id; self.key = key; self.text = text; self.createdAt = now; self.editedAt = now
        }
    }

    /// One device of the user's library (V8): what it can do about summaries and when it was last active, so a device
    /// that cannot summarise can say which one it is waiting for. `id` is derived from the device's install id
    /// (`DeviceRecordID`), never the install id itself. Only this device's own row ever syncs (record type `Device`).
    /// V10 adds the models the device reports and its copy of the shared choices (`model-providers.md`).
    @Model public final class LibraryDevice {
        @Attribute(.unique) public var id: UUID
        public var kind: String = ""                 // CaptureChannel value: "iphone", "ipad", "mac"
        public var appVersion: String = ""
        public var summarizerRaw: String = ""        // SummarizerState
        public var summaryModel: String?             // the model id, e.g. "apple.core3"
        public var activeAt: Date
        public var createdAt: Date
        /// V10: the device's report (`DeviceReport` JSON: its model rows, automatic summaries, away, name, job), stored
        /// exactly as written or received. Synced as the `Device` field `models`. nil = none yet (a V9 device).
        public var modelsData: Data?
        /// V10: this device's copy of the shared choices (`SharedChoices` JSON: the list, removal marks and prompt),
        /// stored exactly as written or received. Synced as the `Device` field `choices`. nil = none yet.
        public var choicesData: Data?
        /// V10, local only (never synced): the account hash (`SyncAccountState.accountHash`) this row's
        /// `choicesData` belongs to; nil when it was edited with sync off. This device's copy counts, and its
        /// `choices` field is sent, only while it equals the current account's hash. Never cleared because the
        /// account changed.
        public var choicesAccount: String?

        public init(id: UUID, kind: String, appVersion: String, summarizerRaw: String, now: Date) {
            self.id = id; self.kind = kind; self.appVersion = appVersion; self.summarizerRaw = summarizerRaw
            self.activeAt = now; self.createdAt = now
        }
    }

    /// A person the owner shares with (V9, `sharing.md`): `label` is the name only the owner sees, `senderName` the
    /// owner's name as that person sees it. Synced as record type `SharePerson` (`shp.<UUID>`). Rules name it by plain
    /// id (`ShareRule.personID`), never by link.
    @Model public final class SharePerson {
        @Attribute(.unique) public var id: UUID
        public var label: String = ""                // trimmed, 1…40 characters
        public var senderName: String = ""           // trimmed, 1…40 characters
        public var createdAt: Date
        /// V11 (`schema-v11.md`): the saved voice (`VoiceProfile.id`) this person is, joining them to their voice in
        /// People. A plain id, never a link. nil = never linked; `SharePerson.unlinkedVoice` (all zeros) = unlinked after
        /// a link, kept as a value so the unlink syncs. Read and write `linkedVoiceProfileID`. Synced as the
        /// `SharePerson` field `voiceProfileID`.
        public var voiceProfileID: UUID?

        public init(id: UUID = UUID(), label: String, senderName: String, createdAt: Date) {
            self.id = id; self.label = label; self.senderName = senderName; self.createdAt = createdAt
        }
    }

    /// One share (V9): person `personID` gets recording or tag `targetID` at `levelRaw`. Plain ids, never links: a rule
    /// whose person, tag or recording is missing is inactive here and never cleared on the server. Duplicates are
    /// allowed; the highest level of a (person, target) wins. `tagNameKey` is the tag's `Folder.nameKey`, kept current; a
    /// rule never resolves by it (a merge by a build that knows no rules is settled when the loser's delete arrives,
    /// `LibraryStore.settleShareRules(ofRemovedTag:)`). Synced as record type `ShareRule`
    /// (`shr.<UUID>`, a random id).
    @Model public final class ShareRule {
        @Attribute(.unique) public var id: UUID
        public var personID: UUID
        public var targetKindRaw: String = ""        // ShareTarget.Kind: "tag" | "recording"
        public var targetID: UUID
        public var tagNameKey: String?
        public var levelRaw: String = ""             // ShareLevel: "summary" | "transcript" | "audio"
        public var createdAt: Date

        public init(id: UUID = UUID(), personID: UUID, targetKindRaw: String, targetID: UUID, tagNameKey: String?,
                    levelRaw: String, createdAt: Date) {
            self.id = id; self.personID = personID; self.targetKindRaw = targetKindRaw; self.targetID = targetID
            self.tagNameKey = tagNameKey; self.levelRaw = levelRaw; self.createdAt = createdAt
        }
    }

    /// The recipient's own summary of a recording shared with them (V9): the user's own data, so it lives here and
    /// syncs across their devices, but it is not a `Recording`, so voice matching and processing never see it, and
    /// Claude access reads it only with its shared copy. `id` is derived from (`ownerKey`, `recordingID`)
    /// (`ReceivedSummaryID`), so the same summary made on two of the recipient's devices is one record and the first in
    /// iCloud is kept. Synced as record type `ReceivedSummary` (`rsm.<UUID>`).
    @Model public final class ReceivedSummary {
        @Attribute(.unique) public var id: UUID
        public var ownerKey: String = ""             // SHA-256 hex of the owner's user record name
        public var recordingID: UUID
        public var summaryData: Data = Data()        // RecordingSummary JSON (V8 format), exactly as written or received
        public var madeAt: Date

        public init(id: UUID, ownerKey: String, recordingID: UUID, summaryData: Data, madeAt: Date) {
            self.id = id; self.ownerKey = ownerKey; self.recordingID = recordingID; self.summaryData = summaryData
            self.madeAt = madeAt
        }
    }
}

public typealias Recording = TranscribeSchemaV13.Recording
public typealias RecordingSpeaker = TranscribeSchemaV13.RecordingSpeaker
public typealias VoiceProfile = TranscribeSchemaV13.VoiceProfile
public typealias VoiceSample = TranscribeSchemaV13.VoiceSample
public typealias Folder = TranscribeSchemaV13.Folder
/// A tag is the `Folder` model (and the synced `Folder` record): new code says `Tag`.
public typealias Tag = Folder
public typealias VoiceNegative = TranscribeSchemaV13.VoiceNegative
public typealias SyncRecordState = TranscribeSchemaV13.SyncRecordState
public typealias SyncAccountState = TranscribeSchemaV13.SyncAccountState
public typealias VoiceGroupLabel = TranscribeSchemaV13.VoiceGroupLabel
public typealias DictationWord = TranscribeSchemaV13.DictationWord
public typealias LibraryDevice = TranscribeSchemaV13.LibraryDevice
public typealias SharePerson = TranscribeSchemaV13.SharePerson
public typealias ShareRule = TranscribeSchemaV13.ShareRule
public typealias ReceivedSummary = TranscribeSchemaV13.ReceivedSummary

public enum TranscribeMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [TranscribeSchemaV1.self, TranscribeSchemaV2.self, TranscribeSchemaV3.self, TranscribeSchemaV4.self,
         TranscribeSchemaV5.self, TranscribeSchemaV6.self, TranscribeSchemaV7.self, TranscribeSchemaV8.self,
         TranscribeSchemaV9.self, TranscribeSchemaV10.self, TranscribeSchemaV11.self,
         TranscribeSchemaV12.self, TranscribeSchemaV13.self]
    }
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: TranscribeSchemaV1.self, toVersion: TranscribeSchemaV2.self),
         .lightweight(fromVersion: TranscribeSchemaV2.self, toVersion: TranscribeSchemaV3.self),
         .lightweight(fromVersion: TranscribeSchemaV3.self, toVersion: TranscribeSchemaV4.self),
         .lightweight(fromVersion: TranscribeSchemaV4.self, toVersion: TranscribeSchemaV5.self),
         .lightweight(fromVersion: TranscribeSchemaV5.self, toVersion: TranscribeSchemaV6.self),
         .lightweight(fromVersion: TranscribeSchemaV6.self, toVersion: TranscribeSchemaV7.self),
         .lightweight(fromVersion: TranscribeSchemaV7.self, toVersion: TranscribeSchemaV8.self),
         .lightweight(fromVersion: TranscribeSchemaV8.self, toVersion: TranscribeSchemaV9.self),
         .lightweight(fromVersion: TranscribeSchemaV9.self, toVersion: TranscribeSchemaV10.self),
         .lightweight(fromVersion: TranscribeSchemaV10.self, toVersion: TranscribeSchemaV11.self),
         .lightweight(fromVersion: TranscribeSchemaV11.self, toVersion: TranscribeSchemaV12.self),
         .lightweight(fromVersion: TranscribeSchemaV12.self, toVersion: TranscribeSchemaV13.self)]
    }
}

// MARK: - Computed accessors (skeleton, final)
public extension TranscribeSchemaV13.Recording {
    var stage: RecordingStage { get { RecordingStage(rawValue: stageRaw) ?? .failed } set { stageRaw = newValue.rawValue } }
    var source: RecordingSource { RecordingSource(rawValue: sourceRaw) ?? .microphone }
    var queueReason: QueueReason? { queueReasonRaw.flatMap(QueueReason.init(rawValue:)) }
    var language: LanguageHint { languageRaw.map(LanguageHint.language) ?? .automatic }
    var transcript: TranscriptDocument? { transcriptData.flatMap { try? TranscriptDocument.decode($0) } }
    /// The typed title, else the automatic title from the summary (V8). A typed title always wins.
    var effectiveTitle: String? { title ?? autoTitle }
    var displayTitle: String { effectiveTitle ?? DisplayFormat.cardDate(createdAt) }
    /// The automatic title is showing: no typed title, and the summary gave one.
    var isTitleAuto: Bool { title == nil && autoTitle != nil }
    /// What `summaryData` holds (`RecordingSummary.read`).
    var storedSummary: StoredSummary { RecordingSummary.read(summaryData) }
    /// Ordinal order; speakers with the same ordinal by smallest id, so the order never depends on the store's.
    var sortedSpeakers: [RecordingSpeaker] {
        speakers.sorted { ($0.ordinal, $0.id.uuidString) < ($1.ordinal, $1.id.uuidString) }
    }
    /// The speakers by smallest id. When several share a key (two devices separated the recording again at once, and
    /// sync kept both new sets), the first one with that key is the one `speaker(_:)` returns: every place that turns
    /// a key into a speaker (naming, the transcript, copied text, the summary's inputs) takes it from here, so they
    /// agree with each other and on every device.
    var speakersByID: [RecordingSpeaker] { speakers.sorted { $0.id.uuidString < $1.id.uuidString } }
    /// The speaker that names `key`: the one with the smallest id when several share it (see `speakersByID`).
    func speaker(_ key: SpeakerKey) -> RecordingSpeaker? {
        speakers.filter { $0.key == key }.min { $0.id.uuidString < $1.id.uuidString }
    }
    /// Speakers that still need a name (unnamed or suggested) with ≥ 3 s clean speech.
    var speakersNeedingName: [RecordingSpeaker] {
        sortedSpeakers.filter {
            ($0.label == .unnamed || $0.label == .suggested) && $0.cleanSeconds >= MatchPolicy.default.minIdentifySeconds
                && !$0.isDiscarded
        }
    }
}
public extension TranscribeSchemaV13.RecordingSpeaker {
    var label: SpeakerLabelState { get { SpeakerLabelState(rawValue: labelRaw) ?? .unnamed } set { labelRaw = newValue.rawValue } }
    var vector: VoiceVector? { vectorData.flatMap { VoiceVector(packed: $0) } }
    /// profile name → snapshot → "Speaker N"
    var displayName: String { profile?.name ?? nameSnapshot ?? "Speaker \(ordinal)" }
    var hasName: Bool { profile != nil || nameSnapshot != nil }
    var canBeRemembered: Bool { cleanSeconds >= MatchPolicy.default.minSampleSeconds && vectorData != nil }
    var coherence: Float? { vectorCoherence.map(Float.init) }
    /// Which stream the speaker was heard on; nil (every recording before V5, every microphone-only recording) and
    /// unknown values read as `.mic`. Writers store the raw value in `captureSource`.
    var source: SpeakerSource { SpeakerSource(stored: captureSource) }
}
public extension TranscribeSchemaV13.VoiceProfile {
    var initial: String { String(name.prefix(1)).uppercased() }
    /// Whether a typed name names this saved voice: case-insensitive only, so "Jose" and "José" stay two people.
    /// The name sheet and the store both use this rule.
    nonisolated static func nameMatches(_ saved: String, _ typed: String) -> Bool {
        saved.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(typed.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) == .orderedSame
    }
    var recordingCount: Int { Set(speakers.compactMap { $0.recording?.id }).count }
    /// Oldest first; samples added at the same moment by id, so row indexes are the same on every draw.
    var sortedSamples: [VoiceSample] {
        samples.sorted { ($0.addedAt, $0.id.uuidString) < ($1.addedAt, $1.id.uuidString) }
    }
}
public extension TranscribeSchemaV13.VoiceSample {
    var origin: SampleOrigin { SampleOrigin(rawValue: originRaw) ?? .strongMatch }   // unknown → least privileged
    /// Derived, never stored (§1.2): not automatic and at least `minSampleSeconds` long.
    var isTrusted: Bool { SampleTrust.isTrusted(origin: origin, speechSeconds: speechSeconds) }
    var vector: VoiceVector? { VoiceVector(packed: vectorData) }
    var clipRange: TimeRange? { if let s = clipStart, let e = clipEnd { TimeRange(start: s, end: e) } else { nil } }
}
public extension TranscribeSchemaV13.VoiceNegative {
    var vector: VoiceVector? { VoiceVector(packed: vectorData) }
}
public extension TranscribeSchemaV13.VoiceGroupLabel {
    /// The anchor's member vectors, bit for bit as saved (`VoiceVector.unpacked`, never `init(packed:)`, which
    /// normalises again and changes bits). Empty when the bytes are empty, the dimension is 0, or the bytes are
    /// unreadable or do not divide into whole vectors.
    var anchors: [VoiceVector] { VoiceVector.unpacked(anchorVectorData, dimension: anchorDimension) }
}
public extension TranscribeSchemaV13.DictationWord {
    /// The aliases with when each was learned, oldest first. A missing time (arrays of unequal length) reads as the
    /// word's creation; setting writes both arrays, index for index.
    var learnedAliases: [LearnedAlias] {
        get {
            aliases.enumerated().map { i, text in
                LearnedAlias(text: text, learnedAt: i < aliasLearnedAt.count ? aliasLearnedAt[i] : createdAt)
            }
        }
        set {
            aliases = newValue.map(\.text)
            aliasLearnedAt = newValue.map(\.learnedAt)
        }
    }
}
public extension TranscribeSchemaV13.ShareRule {
    /// The stored level; nil for a value this build does not know (a newer build's), which makes the rule inactive.
    var level: ShareLevel? { ShareLevel(rawValue: levelRaw) }
    /// The stored target; nil for a kind this build does not know, which makes the rule inactive.
    var target: ShareTarget? { ShareTarget(kindRaw: targetKindRaw, id: targetID) }
}
