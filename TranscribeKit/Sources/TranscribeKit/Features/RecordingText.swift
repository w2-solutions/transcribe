import CoreTransferable
import Foundation
import TranscribeCore
import UniformTypeIdentifiers

/// A stored recording as text, for every copy path in the apps (redesign §5.1): the Copy control, ⇧⌘C and ⌥⇧⌘C, the
/// row menu, auto copy, Share, Export and Copy turn. It names speakers by `RecordingSpeaker.displayName` (the
/// profile's name, the name snapshot, or "Speaker N"), so a suggestion is never printed, and uses the long time form
/// for a recording of an hour or more.
@MainActor public enum RecordingText {
    /// What a turn's speaker key prints as, when the recording has no speaker with that key.
    public static let unknownSpeakerName = "Speaker"

    public static func copy(_ r: Recording, document: TranscriptDocument, style: TranscriptCopy.Style,
                            hideFillers: Bool) -> String {
        TranscriptCopy.body(document, style: style, hideFillers: hideFillers,
                            longForm: DisplayFormat.usesLongTimes(duration: r.duration), name: names(r))
    }

    /// One turn with its speaker and time (the turn menu's Copy turn): "Liam · 0:07\nUh yes, …".
    public static func copyTurn(_ r: Recording, turn: Turn, hideFillers: Bool) -> String {
        TranscriptCopy.turn(text: TranscriptCopy.turnText(turn.text, hideFillers: hideFillers),
                            speakerName: turn.effectiveSpeakerKey.map(names(r)), start: turn.range.start,
                            longForm: DisplayFormat.usesLongTimes(duration: r.duration))
    }

    /// Share and Export: the header (the effective title, date and length, speakers, `tags`) and the body with speakers
    /// and times. The file name uses the effective title too.
    public static func export(_ r: Recording, document: TranscriptDocument, tags: [Tag], hideFillers: Bool) -> TranscriptExport {
        export(r, document: document, tags: tags, hideFillers: hideFillers, locale: .current, timeZone: .current)
    }

    /// `export` with the header's date and the untitled file name written in `locale` and `timeZone`.
    public static func export(_ r: Recording, document: TranscriptDocument, tags: [Tag], hideFillers: Bool,
                              locale: Locale, timeZone: TimeZone) -> TranscriptExport {
        let text = TranscriptCopy.export(document, header: header(r, document: document, tags: tags),
                                         hideFillers: hideFillers, locale: locale, timeZone: timeZone, name: names(r))
        return TranscriptExport(fileName: TranscriptCopy.fileName(title: r.effectiveTitle, start: r.createdAt, timeZone: timeZone),
                                text: text, recordingID: r.id)
    }

    /// The export header: the speakers who have a turn in `document`, in ordinal order, and `tags` in display order.
    public static func header(_ r: Recording, document: TranscriptDocument, tags: [Tag]) -> TranscriptCopy.Header {
        let keys = Set(document.turns.compactMap(\.effectiveSpeakerKey))
        let speakers = r.sortedSpeakers.filter { keys.contains($0.key) }.map(\.displayName)
        let tagNames = tags.sorted(by: Folder.displayOrder).map(\.name)
        return TranscriptCopy.Header(title: r.effectiveTitle, start: r.createdAt, duration: r.duration, speakers: speakers,
                                     tags: tagNames)
    }

    /// Speaker key → display name, looked up once per call.
    static func names(_ r: Recording) -> (SpeakerKey) -> String {
        let byKey = Dictionary(r.speakersByID.map { ($0.key, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        return { byKey[$0] ?? unknownSpeakerName }
    }
}

/// A transcript to share, export or drag (redesign §5.1): a UTF-8 plain-text file named `fileName`, or its text for a
/// plain-text drop.
///
/// The file Share and Export hand over is a copy of the transcript, so it never outlives the recording: each one is
/// written under `tmp/Exports/<recording id>/`, which `removeTemporaryFiles(recordingID:)` empties when the recording
/// is deleted (here or by sync), and `removeAllTemporaryFiles()` empties at every launch.
public struct TranscriptExport: Transferable, Sendable, Equatable {
    public let fileName: String
    public let text: String
    /// The recording the text came from; nil only for a text that belongs to no recording.
    public let recordingID: UUID?

    public init(fileName: String, text: String, recordingID: UUID? = nil) {
        self.fileName = fileName
        self.text = text
        self.recordingID = recordingID
    }

    /// Where every shared or exported transcript file is written: `tmp/Exports/` (a test's own folder while
    /// `temporaryRootOverride` is bound).
    public static var temporaryRoot: URL {
        temporaryRootOverride
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    /// Tests only: an `Exports` folder of their own, so a parallel launch's cleanup never touches their files.
    @TaskLocal public static var temporaryRootOverride: URL?

    /// The recording's own folder under `temporaryRoot` ("Unfiled" for a text with no recording).
    static func temporaryFolder(recordingID: UUID?) -> URL {
        temporaryRoot.appendingPathComponent(recordingID?.uuidString ?? "Unfiled", isDirectory: true)
    }

    /// Writes the text to `fileName` in a folder of its own under the recording's folder, so two exports of the same
    /// title never overwrite each other.
    public func writeTemporaryFile() throws -> URL {
        let folder = Self.temporaryFolder(recordingID: recordingID)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    /// Deletes every file shared or exported from the recording (its transcript is being deleted).
    public static func removeTemporaryFiles(recordingID: UUID) {
        try? FileManager.default.removeItem(at: temporaryFolder(recordingID: recordingID))
    }

    /// Deletes every shared or exported transcript file, including the `Export-<id>` folders earlier builds left
    /// beside `temporaryRoot`. Run at launch, before anything can share.
    public static func removeAllTemporaryFiles() {
        let fm = FileManager.default
        let root = temporaryRoot
        try? fm.removeItem(at: root)
        let tmp = root.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasPrefix("Export-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(name, isDirectory: true))
        }
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { export in
            SentTransferredFile(try export.writeTemporaryFile())
        }
        ProxyRepresentation { $0.text }
    }
}
