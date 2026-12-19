import Foundation
import TranscribeCore

// Teaching naming once (glass build of 2026-12-19, decision 1; boards M-Naming-First and P-Transcript-First): the
// one-time "Who’s speaking?" prompt on a finished transcript, the payoff toast after a naming save, and the one line
// the first automatic label ever shows. Pure; the views (`NamingCoachCard`, `RecognisedLine`, the payoff toast) only
// draw what these return, and `AppSettings.namingCoachDone` / `firstAutoLabelSeen` remember that each has happened.

public enum NamingCoach {
    /// A speaker the prompt offers to name.
    public struct Candidate: Equatable, Sendable, Identifiable {
        public var key: SpeakerKey
        /// "Speaker 2".
        public var name: String
        public var slot: Int
        public var totalSeconds: Double
        public var id: SpeakerKey { key }

        public init(key: SpeakerKey, name: String, slot: Int, totalSeconds: Double) {
            self.key = key; self.name = name; self.slot = slot; self.totalSeconds = totalSeconds
        }
    }

    /// The most speakers the prompt lists (the Mac's rows; the iPhone names the first).
    public static let maxCandidates = 3

    /// The speakers the prompt offers: those that need a name (`TranscriptSpeaker.needsName`, which leaves discarded
    /// voices out), the one who talked most first (ties in speaker order), at most three.
    public static func candidates(_ speakers: [TranscriptSpeaker]) -> [Candidate] {
        let needing = speakers.filter { $0.needsName && !$0.isDiscarded }
        let sorted = needing.sorted { a, b in
            if a.totalSeconds != b.totalSeconds { return a.totalSeconds > b.totalSeconds }
            return a.ordinal < b.ordinal
        }
        return sorted.prefix(maxCandidates).map { speaker in
            Candidate(key: speaker.key, name: speaker.name, slot: speaker.slot, totalSeconds: speaker.totalSeconds)
        }
    }

    /// The prompt shows only while the user has no saved person, has neither named anyone nor chosen Not now on this
    /// device, the transcript is ready, and someone in it needs a name.
    public static func showsPrompt(savedPeople: Int, coachDone: Bool, stageIsReady: Bool, candidates: Int) -> Bool {
        savedPeople == 0 && !coachDone && stageIsReady && candidates > 0
    }

    public static let promptTitle = "Who’s speaking?"

    /// Under the title. The Mac lists the speakers with a name field each; the iPhone offers one.
    public static func promptBody(platform: DevicePlatform) -> String {
        switch platform {
        case .mac:
            "Name a voice once. Transcribe labels that person here and recognises them in new recordings."
        case .iPhone, .iPad:
            "Name a voice once. Transcribe labels that person in every recording from now on."
        }
    }

    /// The iPhone's button: "Name Speaker 2".
    public static func nameButton(_ speaker: String) -> String { "Name \(speaker)" }

    /// The button that ends the prompt, as the iPhone writes it; `notNowTitle(platform:)` gives the Mac's title case.
    public static let notNow: String = "Not now"

    /// "Not now" on the iPhone and iPad, "Not Now" on the Mac (a button title there).
    public static func notNowTitle(platform: DevicePlatform) -> String {
        platform == .mac ? "Not Now" : notNow
    }

    /// The toast after a naming save: "Priya · 14 turns labelled. Recognised automatically in new recordings."; with
    /// Remember off, or when no sample was stored, only "Priya · 14 turns labelled." ("1 turn labelled").
    public static func payoff(name: String, turns: Int, remembered: Bool) -> String {
        let count = max(0, turns)
        let labelled = "\(name) · \(count) \(count == 1 ? "turn" : "turns") labelled."
        return remembered ? labelled + " Recognised automatically in new recordings." : labelled
    }

    /// The one line the first automatic label ever shows: "Recognised Karan automatically." ("Karan and Priya",
    /// "Karan, Priya and Sam" when the recording has several). nil once it has been seen on this device
    /// (`AppSettings.firstAutoLabelSeen`), or when nobody in `speakers` was labelled automatically.
    public static func recognisedLine(alreadySeen: Bool, speakers: [TranscriptSpeaker]) -> String? {
        guard !alreadySeen else { return nil }
        var seen = Set<String>()
        let names = speakers
            .filter { $0.label == .autoLabelled && !$0.isDiscarded }
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !names.isEmpty else { return nil }
        return "Recognised \(list(names)) automatically."
    }

    /// "Karan", "Karan and Priya", "Karan, Priya and Sam".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

/// One payoff toast: a new id per save, so two saves in a row show two toasts.
public struct NamingPayoff: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var text: String

    public init(name: String, turns: Int, remembered: Bool) {
        id = UUID()
        text = NamingCoach.payoff(name: name, turns: turns, remembered: remembered)
    }
}
