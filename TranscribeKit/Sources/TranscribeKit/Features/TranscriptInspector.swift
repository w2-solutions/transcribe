import Foundation
import TranscribeCore

// The Mac transcript's inspector (glass build of 2026-12-19; boards Main, M-Transcript-Info, M-Transcript-Chat):
// its tabs, its remembered state (`AppSettings.macInspectorOpen`, `macInspectorTab`) and what the Info tab lists.
// Pure; `TranscriptInspectorView` draws it.

public enum TranscriptInspectorTab: String, Sendable, CaseIterable {
    case summary, info, chat

    public var title: String {
        switch self {
        case .summary: "Summary"
        case .info: "Info"
        case .chat: "Chat"
        }
    }
}

public struct TranscriptInspectorState: Equatable, Sendable {
    public var isOpen: Bool
    public var tab: TranscriptInspectorTab

    public init(isOpen: Bool = true, tab: TranscriptInspectorTab = .summary) {
        self.isOpen = isOpen; self.tab = tab
    }

    /// From the stored values (`AppSettings.macInspectorOpen`, `macInspectorTab`); a tab this build doesn't know
    /// reads as Summary.
    public init(isOpen: Bool, tabRaw: String) {
        self.init(isOpen: isOpen, tab: TranscriptInspectorTab(rawValue: tabRaw) ?? .summary)
    }

    /// What `AppSettings.macInspectorTab` stores.
    public var tabRaw: String { tab.rawValue }

    /// Chat shows: the inspector is open at Chat (the Mac's `MacSelection.chatOpen`).
    public var showsChat: Bool { isOpen && tab == .chat }

    /// `chatOpen`'s setter: true opens the inspector at Chat; false closes the inspector only while it is at Chat (at
    /// another tab nothing changes: Chat is already not showing).
    public mutating func setShowsChat(_ shows: Bool) {
        if shows {
            isOpen = true
            tab = .chat
        } else if tab == .chat {
            isOpen = false
        }
    }
}

public enum TranscriptInfo {
    /// A speaker in the Info tab's People section, with their talk time.
    public struct Person: Equatable, Sendable, Identifiable {
        public var key: SpeakerKey
        public var name: String
        public var slot: Int
        public var label: SpeakerLabelState
        /// "You", "Recognised", "Priya?"; nil for none.
        public var note: String?
        /// The speaker's talk time in this recording (`TranscriptSpeaker.totalSeconds`).
        public var seconds: Double
        /// Their share of everyone's talk time here, 0...1.
        public var share: Double
        /// "18:20 · 44%".
        public var talkText: String
        public var id: SpeakerKey { key }

        public init(key: SpeakerKey, name: String, slot: Int, label: SpeakerLabelState, note: String? = nil,
                    seconds: Double, share: Double, talkText: String) {
            self.key = key; self.name = name; self.slot = slot; self.label = label; self.note = note
            self.seconds = seconds; self.share = share; self.talkText = talkText
        }
    }

    public static let youNote = "You"
    public static let recognisedNote = "Recognised"
    public static let talkTimeHeading = "Talk time"

    /// The People section: every speaker that is not discarded, the one who talked most first (ties in speaker
    /// order), each with their talk time and share of the listed speakers' total. The note is "You" for the user's
    /// own profile (`meProfileID`), else "Recognised" for an automatic label, else "Priya?" for a suggestion.
    public static func people(_ speakers: [TranscriptSpeaker], meProfileID: UUID?) -> [Person] {
        let shown = speakers.filter { !$0.isDiscarded }
        let total = shown.reduce(0.0) { sum, speaker in sum + max(0, speaker.totalSeconds) }
        let sorted = shown.sorted { a, b in
            if a.totalSeconds != b.totalSeconds { return a.totalSeconds > b.totalSeconds }
            return a.ordinal < b.ordinal
        }
        return sorted.map { speaker in
            let seconds = max(0, speaker.totalSeconds)
            let share = total > 0 ? seconds / total : 0
            return Person(key: speaker.key, name: speaker.name, slot: speaker.slot, label: speaker.label,
                          note: note(speaker, meProfileID: meProfileID), seconds: seconds, share: share,
                          talkText: talkText(seconds: seconds, share: share))
        }
    }

    static func note(_ speaker: TranscriptSpeaker, meProfileID: UUID?) -> String? {
        if let me = meProfileID, speaker.isLabelled, speaker.profileID == me { return youNote }
        switch speaker.label {
        case .autoLabelled: return recognisedNote
        case .suggested: return speaker.suggestedName.map { $0 + "?" }
        case .unnamed, .named: return nil
        }
    }

    /// "18:20 · 44%": the time as the transcript writes a length, the share to the nearest percent.
    public static func talkText(seconds: Double, share: Double) -> String {
        let percent = Int((min(max(share, 0), 1) * 100).rounded())
        return "\(DisplayFormat.duration(seconds)) · \(percent)%"
    }

    /// The Info tab's sections, in order; a section with nothing to show is left out.
    public static let sections = ["People", "Space", "Tags", "Sections", "Shared with", "Source"]

    /// The Source section's line: "Microphone and Mac audio · recorded on this Mac". `source` nil (an import, or a
    /// recording that names no source): "Recorded on this Mac". `platform` is the device the recording was made on;
    /// `onThisDevice` false (a recording synced from another device) says "recorded on an iPhone" instead of "this".
    public static func sourceLine(source: CaptureSources?, platform: DevicePlatform,
                                  onThisDevice: Bool = true) -> String {
        let place = onThisDevice ? "this \(platform.noun)" : "\(platform == .mac ? "a" : "an") \(platform.noun)"
        guard let source else { return "Recorded on \(place)" }
        return "\(RecordingSourceCopy.title(source)) · recorded on \(place)"
    }
}
