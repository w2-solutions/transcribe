import Foundation
import TranscribeCore

// The Name sheet's redesign of 2026-12-16 (board T-iPhone-Name; `people.md` "Name a speaker"; tranche 2.5): Discard
// Voice, the order of the saved voices, and the Listen card's line when the audio is not on this device. What Save
// writes is unchanged (`NameSpeakerModel.swift`); Discard writes through `LibraryStore+Discard.swift` (tranche 1.6).

/// What a Discard Voice gives its Undo: the discarded voice (for `undoDiscardSpeaker`) and the name the toast shows.
public struct DiscardUndo: Equatable, Sendable, Identifiable {
    public var voice: DiscardedVoice
    /// "Speaker 3": the voice's name as the transcript keeps it.
    public var speakerName: String

    public init(voice: DiscardedVoice, speakerName: String) {
        self.voice = voice
        self.speakerName = speakerName
    }

    public var id: String { "\(voice.recordingID.uuidString)-\(voice.key)" }

    /// "Discarded “Speaker 3”"
    public var toast: String { NameSpeakerCopy.discardedToast(speakerName) }
}

/// The Name sheet's words for Discard Voice and the Listen card.
public enum NameSpeakerCopy {
    public static let discardTitle = "Discard Voice"
    public static let notNowTitle = "Not now"
    public static let undoTitle = "Undo"
    /// How long the Undo toast stays: 5 s (`people.md` "Discard Voice").
    public static let undoSeconds = 5

    /// The footnote under the buttons: "Discard keeps “Speaker 2” in this transcript, learns nothing and never asks
    /// about this voice again."
    public static func discardNote(_ speakerName: String) -> String {
        "Discard keeps \u{201C}\(speakerName)\u{201D} in this transcript, learns nothing and never asks about this voice again."
    }

    /// "Discarded “Speaker 3”"
    public static func discardedToast(_ speakerName: String) -> String {
        "Discarded \u{201C}\(speakerName)\u{201D}"
    }

    /// The Listen card's line while the clips cannot play here, or nil when the audio is on this device. Audio that is
    /// in iCloud (waiting, downloading, or a failed download) reads "Audio is in iCloud. It plays once it's
    /// downloaded."; anything else says what the transcript's audio banner says ("Audio is on your iPhone and isn't in
    /// iCloud yet…", "Audio is in iCloud. Turn on Sync audio in Settings to play it here.", "Update Transcribe to play
    /// this audio.").
    public static func audioLine(_ state: RecordingAudioState, copy: DeviceCopy) -> String? {
        switch state {
        case .local:
            return nil
        case .downloading, .inICloud, .failed:
            return "Audio is in iCloud. It plays once it's downloaded."
        case .checking, .notInICloud, .syncAudioOffHere, .syncOffHere, .needsUpdate:
            return copy.audioBanner(state)?.text
        }
    }

    /// What the sheet says when Discard Voice fails.
    public static func discardMessage(for error: any Error) -> String {
        switch error {
        case StoreError.notFound: "This recording or voice no longer exists."
        case StoreError.invariant: "This voice has a name now, so it can't be discarded."
        default: "Couldn't discard this voice. Please try again."
        }
    }
}

public extension NameSpeakerModel {
    // MARK: Discard Voice

    /// Whether the sheet offers Discard Voice: only when naming a whole speaker ("Who is this?", never "Who said
    /// this?"), for a voice without a name (unnamed, or suggested and not yet named) that is not discarded already.
    /// `hasName` and `isDiscarded` are the stored speaker's (`RecordingSpeaker.hasName`, `.isDiscarded`). "You" is never
    /// an unnamed voice, so it is never offered.
    func offersDiscard(hasName: Bool, isDiscarded: Bool) -> Bool {
        Self.offersDiscard(mode: mode, label: subject.label, hasName: hasName, isDiscarded: isDiscarded)
    }

    /// The rule behind `offersDiscard(hasName:isDiscarded:)`, pure.
    static func offersDiscard(mode: Mode, label: SpeakerLabelState, hasName: Bool, isDiscarded: Bool) -> Bool {
        guard mode == .name, !hasName, !isDiscarded else { return false }
        return label == .unnamed || label == .suggested
    }

    /// "Discard keeps “Speaker 2” in this transcript, …"
    var discardNote: String { NameSpeakerCopy.discardNote(subject.displayName) }

    /// Discards the voice (`LibraryStoring.discardSpeaker`): it keeps "Speaker N", learns nothing and is never asked
    /// about again. Returns what the caller's Undo toast needs. Throws what the store throws (`StoreError.invariant`
    /// for a voice that has a name by now).
    @discardableResult
    func discard(using store: any LibraryStoring) throws -> DiscardUndo {
        let voice = try store.discardSpeaker(recordingID: recordingID, key: subject.key)
        return DiscardUndo(voice: voice, speakerName: subject.displayName)
    }

    // MARK: Saved voices

    /// The saved voices in the sheet's order (`people.md`): the suggestion first, then by the most recent recording
    /// each was heard in (`lastHeard`, newest first; never heard last), then by name, and "You" last.
    func savedVoicesInSheetOrder(lastHeard: [UUID: Date]) -> [ProfileOption] {
        Self.sheetOrder(profiles, suggested: subject.suggestedProfileID, lastHeard: lastHeard)
    }

    /// The rule behind `savedVoicesInSheetOrder(lastHeard:)`, pure.
    static func sheetOrder(_ options: [ProfileOption], suggested: UUID?, lastHeard: [UUID: Date]) -> [ProfileOption] {
        func rank(_ o: ProfileOption) -> Int {
            if o.id == suggested { return 0 }
            return o.isMe ? 2 : 1
        }
        return options.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            let da = lastHeard[a.id], db = lastHeard[b.id]
            if da != db {
                guard let da else { return false }
                guard let db else { return true }
                return da > db
            }
            let byName = a.name.localizedCaseInsensitiveCompare(b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// When each saved voice was last heard: the newest `createdAt` of the recordings it names or labels a speaker in.
    /// Voices never heard in a recording are left out.
    static func lastHeard(_ profiles: [VoiceProfile]) -> [UUID: Date] {
        var result: [UUID: Date] = [:]
        for profile in profiles {
            let newest = profile.speakers.compactMap { $0.recording?.createdAt }.max()
            if let newest { result[profile.id] = newest }
        }
        return result
    }
}
