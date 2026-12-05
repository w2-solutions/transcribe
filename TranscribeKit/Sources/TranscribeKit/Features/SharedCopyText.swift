import CryptoKit
import Foundation
import TranscribeCore

/// A shared copy as text (`sharing-ui.md` "Kit types"), the `RecordingText` of the recipient: Copy, Copy turn, Share and
/// Export of a copy's transcript, with the speaker names the sender sent (`SharedSpeaker.printedName`: the name, else
/// "Speaker N"). The recipient may copy and export the text, never the audio file. Exports go in a stable folder per
/// copy (`exportID`), removed with `TranscriptExport.removeTemporaryFiles(recordingID:)` when the copy is withdrawn or
/// the user stops receiving.
public enum SharedCopyText {
    /// The parts of a copy the text needs.
    public struct Source: Sendable, Equatable {
        public var copyKey: String
        public var title: String?
        public var createdAt: Date
        public var duration: Double
        public var speakers: [SharedSpeaker]

        public init(copyKey: String, title: String?, createdAt: Date, duration: Double, speakers: [SharedSpeaker]) {
            self.copyKey = copyKey; self.title = title; self.createdAt = createdAt; self.duration = duration
            self.speakers = speakers
        }
    }

    /// The whole transcript.
    public static func copy(_ s: Source, document: TranscriptDocument, style: TranscriptCopy.Style,
                            hideFillers: Bool) -> String {
        TranscriptCopy.body(document, style: style, hideFillers: hideFillers,
                            longForm: DisplayFormat.usesLongTimes(duration: s.duration), name: names(s))
    }

    /// One turn with its speaker and time: "Sam · 0:07\nUh yes, …".
    public static func copyTurn(_ s: Source, turn: Turn, hideFillers: Bool) -> String {
        TranscriptCopy.turn(text: TranscriptCopy.turnText(turn.text, hideFillers: hideFillers),
                            speakerName: turn.effectiveSpeakerKey.map(names(s)), start: turn.range.start,
                            longForm: DisplayFormat.usesLongTimes(duration: s.duration))
    }

    /// Share and Export: the header (the sent title, if any; the date and length; the speakers who speak) and the
    /// body. No tags: a copy carries none.
    public static func export(_ s: Source, document: TranscriptDocument, hideFillers: Bool,
                              locale: Locale = .current, timeZone: TimeZone = .current) -> TranscriptExport {
        let keys = Set(document.turns.compactMap(\.effectiveSpeakerKey))
        let speakers = s.speakers.filter { keys.contains($0.key) }.sorted { $0.ordinal < $1.ordinal }.map(\.printedName)
        let header = TranscriptCopy.Header(title: s.title, start: s.createdAt, duration: s.duration, speakers: speakers,
                                           tags: [])
        let text = TranscriptCopy.export(document, header: header, hideFillers: hideFillers, locale: locale,
                                         timeZone: timeZone, name: names(s))
        return TranscriptExport(fileName: TranscriptCopy.fileName(title: s.title, start: s.createdAt, timeZone: timeZone),
                                text: text, recordingID: exportID(copyKey: s.copyKey))
    }

    /// The stable id of a copy's export folder: a version 8 UUID from SHA-256 of the copy key, so it never equals a
    /// recording id of the user's own library and the same copy always writes to one folder.
    public static func exportID(copyKey: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(("transcribe.sharedExport|" + copyKey).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Deletes every file shared or exported from the copy (it was withdrawn, or the user stopped receiving).
    public static func removeExports(copyKey: String) {
        TranscriptExport.removeTemporaryFiles(recordingID: exportID(copyKey: copyKey))
    }

    /// Speaker key → printed name; a key the copy does not list prints "Speaker".
    static func names(_ s: Source) -> (SpeakerKey) -> String {
        let byKey = Dictionary(s.speakers.map { ($0.key, $0.printedName) }, uniquingKeysWith: { a, _ in a })
        return { byKey[$0] ?? "Speaker" }
    }
}

public extension SharedCopyText.Source {
    @MainActor init(_ copy: SharedCopy) {
        self.init(copyKey: copy.key, title: copy.title, createdAt: copy.createdAt, duration: copy.duration,
                  speakers: copy.speakers ?? [])
    }
}
