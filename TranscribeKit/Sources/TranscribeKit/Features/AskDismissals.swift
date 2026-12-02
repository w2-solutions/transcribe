import Foundation
import Observation
import TranscribeCore

/// The "Is this Karan?" questions the user dismissed with Not now (×), one per recording and speaker (redesign §5.7).
/// Pure: `AskDismissals` stores it. Entries are "<recording id>/<speaker key>", oldest first; past `cap` the oldest go,
/// so the list never grows without bound.
public struct AskDismissalList: Equatable, Sendable {
    public static let cap = 500
    public private(set) var entries: [String]

    public init(entries: [String] = []) {
        var list: [String] = []
        var seen = Set<String>()
        for entry in entries where seen.insert(entry).inserted { list.append(entry) }
        self.entries = Array(list.suffix(Self.cap))
    }

    public static func entry(recordingID: UUID, speaker: SpeakerKey) -> String { "\(recordingID.uuidString)/\(speaker)" }

    public func contains(recordingID: UUID, speaker: SpeakerKey) -> Bool {
        entries.contains(Self.entry(recordingID: recordingID, speaker: speaker))
    }

    /// Adds the question once; a repeat changes nothing. Past `cap`, the oldest entries are dropped.
    public mutating func add(recordingID: UUID, speaker: SpeakerKey) {
        let entry = Self.entry(recordingID: recordingID, speaker: speaker)
        guard !entries.contains(entry) else { return }
        entries.append(entry)
        if entries.count > Self.cap { entries.removeFirst(entries.count - Self.cap) }
    }
}

/// The dismissed questions of this device, kept in `UserDefaults` under "transcript.dismissedAsks" (the settings'
/// suite; a fresh suite in UI tests). Never synced: dismissing a question on the Mac leaves it on the iPhone. Owned by
/// `AppEnvironment` (`env.askDismissals`).
@MainActor @Observable public final class AskDismissals {
    public static let key = "transcript.dismissedAsks"

    @ObservationIgnored private let defaults: UserDefaults
    public private(set) var list: AskDismissalList

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        list = AskDismissalList(entries: defaults.stringArray(forKey: Self.key) ?? [])
    }

    public func isDismissed(recordingID: UUID, speaker: SpeakerKey) -> Bool {
        list.contains(recordingID: recordingID, speaker: speaker)
    }

    public func dismiss(recordingID: UUID, speaker: SpeakerKey) {
        var next = list
        next.add(recordingID: recordingID, speaker: speaker)
        guard next != list else { return }
        list = next
        defaults.set(list.entries, forKey: Self.key)
    }
}
