import Foundation

/// "Copy when a recording finishes" (`settings.autoCopy`). Manual copies never read it: they always include speakers
/// and times (redesign §5.1, §5.10).
public enum CopyFormat: String, Sendable, Codable, CaseIterable {
    case off, textOnly, withSpeakers
    public var title: String {
        switch self { case .off: "Off"; case .textOnly: "Text only"; case .withSpeakers: "With speakers and times" }
    }
}

public enum TranscriptFormatter {
    /// The older entry point, kept so existing callers compile; it delegates to `TranscriptCopy.body`. New code calls
    /// `TranscriptCopy` (or `RecordingText` in the kit) directly. To be removed once no caller is left (F2).
    ///
    /// textOnly: turn texts separated by blank lines. withSpeakers and off: "Liam · 0:01\nHey, Karan…" with
    /// `DisplayFormat.turnTime`. Without the recording's duration here, the long form is used when the transcript
    /// itself reaches an hour.
    public static func plainText(_ document: TranscriptDocument, format: CopyFormat, removeFillers: Bool,
                                 speakerName: (SpeakerKey) -> String) -> String {
        let end = document.turns.map(\.range.end).max() ?? 0
        return TranscriptCopy.body(document, style: format == .textOnly ? .textOnly : .withSpeakersAndTimes,
                                   hideFillers: removeFillers, longForm: DisplayFormat.usesLongTimes(duration: end),
                                   name: speakerName)
    }
}
