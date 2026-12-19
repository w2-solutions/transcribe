import Foundation
import TranscribeCore

// The Mac Record button's menu (glass build of 2026-12-19; board M-RecordMenu): one verb per source, with the current
// one ticked. Choosing a verb starts a recording from that source and makes it the source for the shortcut, the menu
// bar item and call prompts (`MacRecordingStarter.record(from:origin:)`), as the source menu did. Pure.

public struct RecordMenuModel: Equatable, Sendable {
    public struct Verb: Equatable, Sendable, Identifiable {
        public var source: CaptureSources
        /// "Record Mic and Mac Audio".
        public var title: String
        /// The source new recordings use now (the menu's tick).
        public var isCurrent: Bool
        /// `source.rawValue`.
        public var id: String

        public init(source: CaptureSources, title: String, isCurrent: Bool) {
            self.source = source; self.title = title; self.isCurrent = isCurrent; self.id = source.rawValue
        }
    }

    /// "Record Mic and Mac Audio", "Record Microphone Only", "Record Mac Audio Only"; empty when this Mac's engine
    /// cannot record Mac audio (the button then only records the microphone, and the menu holds no source).
    public var verbs: [Verb]
    /// false while a recording runs, starts or stops: every source control is disabled then.
    public var isEnabled: Bool

    public init(verbs: [Verb], isEnabled: Bool) {
        self.verbs = verbs; self.isEnabled = isEnabled
    }

    /// The menu's order: the default first.
    public static let order: [CaptureSources] = [.both, .microphone, .macAudio]

    public static let heading = RecordingSourceCopy.recordFromTitle
    public static let footnote = "Choosing one starts a recording and makes it the source for the shortcut, the menu bar and call prompts."
    public static let buttonTitle = "Record"

    /// The capsule while a recording runs: "Stop · 12:04".
    public static func stopTitle(elapsed: String) -> String { "Stop · \(elapsed)" }

    /// A verb's title.
    public static func verbTitle(_ source: CaptureSources) -> String {
        switch source {
        case .both: "Record Mic and Mac Audio"
        case .microphone: "Record Microphone Only"
        case .macAudio: "Record Mac Audio Only"
        }
    }

    /// - Parameters:
    ///   - current: `AppSettings.recordingSource`.
    ///   - macAudioAvailable: this engine can record Mac audio (`env.macAudioAvailable`).
    ///   - busy: the recorder is not idle, or a start is under way.
    public static func make(current: CaptureSources, macAudioAvailable: Bool, busy: Bool) -> RecordMenuModel {
        let verbs: [Verb] = macAudioAvailable
            ? order.map { Verb(source: $0, title: verbTitle($0), isCurrent: $0 == current) }
            : []
        return RecordMenuModel(verbs: verbs, isEnabled: !busy)
    }
}
