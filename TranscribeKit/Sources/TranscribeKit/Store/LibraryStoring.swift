import Foundation
import SwiftData
import TranscribeCore

@MainActor
public protocol LibraryStoring: AnyObject, Sendable {
    var context: ModelContext { get }

    // MARK: Capture channels
    /// Idempotent launch backfill (§6.4): recordings with no capture channel get this device's channel; samples and
    /// negatives with none take their source recording's channel when it still exists, else this device's; group labels
    /// with text and an empty channel (seeded) take this device's. One save, only when something changed. Never deletes
    /// anything. Returns the number of rows stamped.
    func stampCaptureChannels() throws -> Int

    // MARK: Local audio (§8.5)
    /// Whether this device has the recording's audio (the file `audioFileName` names). A recording synced from another
    /// device has it once its copy is downloaded; until then the audio is not on this device (not in iCloud, not
    /// downloaded yet, or not syncing here), and neither is the audio of a recording whose file was lost.
    func hasLocalAudio(_ recording: Recording) -> Bool
    /// Launch sweep: deletes `Audio/*.wav` and `Audio/*.m4a` files that no recording row names, when older than
    /// `minimumAge` (so a capture that has not saved its row yet is never touched). Returns the number of files deleted.
    @discardableResult func sweepOrphanAudio(minimumAge: TimeInterval, now: Date) throws -> Int
    /// Launch, before the sweep: a ready row whose named file is missing but a downloaded copy `Audio/<id>.m4a`
    /// exists is pointed at it. Returns the rows fixed. Stores that keep no audio (test doubles) return 0.
    @discardableResult func adoptStrayDownloads() throws -> Int

    // MARK: Recording lifecycle
    /// Stage .capturing. `captureSources` other than the microphone are saved at once as a provisional capture
    /// detail (sources and input only), so a capture salvaged after a crash or a failed stop is still processed as
    /// what it captured; `finishCapture` replaces it with the full detail.
    func createRecording(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource,
                         captureSources: CaptureSources) throws
    func finishCapture(id: UUID, audio: CapturedAudio, language: LanguageHint) throws                         // → .queued
    func discardRecording(id: UUID) throws                                                                   // deletes row + file
    func snapshot(of id: UUID) throws -> RecordingSnapshot
    func setStage(_ stage: RecordingStage, queueReason: QueueReason?, for id: UUID) throws
    /// → .transcribed; sets previewText, searchText, asrModelID, transcriptData (paragraph turns).
    func checkpointTranscript(id: UUID, document: TranscriptDocument) throws
    /// → .separated; replaces speakers with drafts (provisional slots via ColourAssigner without profiles).
    func checkpointSeparation(id: UUID, document: TranscriptDocument, speakers: [SpeakerDraft]) throws
    func probes(for id: UUID) throws -> [SpeakerProbe]
    func matchCandidates(modelKey: String) throws -> [ProfileCandidate]
    /// Unnamed (or snapshot-named) voices from past ready recordings on this model, for the auto-label margin (§1.5).
    func matchCohort(modelKey: String, excludingRecording: UUID) throws -> [VoiceVector]
    /// → .ready; applies labels, colour slots, automatic samples, hasUnseenResult and each speaker's match trace;
    /// returns counts.
    func applyMatches(id: UUID, decisions: [SpeakerKey: MatchDecision], traces: [SpeakerKey: MatchTrace],
                      policy: MatchPolicy) throws -> ProcessingOutcome
    /// → .ready with speaker-less transcript (no speech, identify-off, or recognise-off without matching).
    func finishWithoutMatching(id: UUID, document: TranscriptDocument?, noSpeech: Bool) throws -> ProcessingOutcome
    func markFailed(id: UUID, message: String) throws
    /// Counts one processing attempt, persisted before the run starts so a run the OS kills still counts.
    func incrementAttempt(id: UUID) throws -> Int
    /// Gives back an attempt whose run was pre-empted (capture, background expiry, models missing, cancelled).
    func releaseAttempt(id: UUID) throws
    func resetForRetry(id: UUID) throws                       // attemptCount = 0, failure cleared, → .queued
    func recoveryCandidates() throws -> [RecoverySnapshot]    // stage < .ready (including .capturing)
    func repairCaptured(id: UUID, duration: TimeInterval, peaks: [Float]) throws   // after WAVRepair → .queued

    // MARK: Library edits
    func rename(id: UUID, title: String?) throws
    func markSeen(id: UUID) throws
    func delete(id: UUID) throws                              // row, speakers, audio file; samples keep vectors

    // MARK: Tags (V6; a tag is a `Folder`, see `Tag`)
    // Every tag write on a recording changes the recording's row in the same save, so sync's change detector picks
    // the recording up the way it picks up a folder move.

    /// Finds or makes the tag named `name` (trimmed). A tag's emoji is the first character of its name ("💼 Work";
    /// `TagName`, `Folder.emoji`, `Folder.title`): `emoji` (one emoji, or nil) is put before the title, replacing an
    /// emoji typed in `name`. Matched by `Folder.sameTag`: "work " finds "Work", and "work" or "📁 Work" finds
    /// "💼 Work" (it is returned as it is; its emoji is not changed). Returns the existing tag's id without saving
    /// when one matches (the oldest, when several do), else inserts a tag and saves. Throws `StoreError.invalidName`
    /// for an empty title, a title over `Folder.maxNameLength` (40) characters, or an `emoji` that is not one emoji.
    /// Never touches a recording.
    @discardableResult func createTag(name: String, emoji: String?) throws -> UUID
    /// Renames the tag to the title `name` (trimmed; `StoreError.invalidName` when empty or over 40 characters). The tag
    /// keeps its emoji unless `name` starts with one of its own ("📁 Clients"). A name or title taken by another tag
    /// (`Folder.sameTag`) merges this tag into that one: every recording with this tag gets the other tag instead (and
    /// keeps its primary tag on it when this was the primary), then this tag is deleted; the surviving tag keeps its
    /// own name. A rename to the same title in other letter case renames in place. Recordings are never deleted.
    func renameTag(id: UUID, name: String) throws
    /// Sets the tag's emoji (exactly one emoji; `StoreError.invalidName` otherwise) or clears it with nil, so the tag
    /// draws its default (`Folder.displayEmoji`). Keeps the title. Syncs as a rename. Saves only when it changed.
    func setTagEmoji(id: UUID, emoji: String?) throws
    /// Takes the tag off every recording (the next tag becomes the primary where it was), then deletes the tag.
    /// Recordings are never deleted.
    func deleteTag(id: UUID) throws
    /// Sets the recording's tags. Every id new to the recording must name a tag on this device
    /// (`StoreError.notFound` otherwise); ids the recording already carries whose tag has not arrived yet are kept,
    /// since no screen can show them to remove. An empty set is a real "no tags". Saves only when something changed.
    func setTags(recordingID: UUID, tagIDs: Set<UUID>) throws
    /// Adds one tag to the recording (nothing when it already has it).
    func addTag(_ tagID: UUID, toRecording recordingID: UUID) throws
    /// Removes one tag from the recording (nothing when it does not have it).
    func removeTag(_ tagID: UUID, fromRecording recordingID: UUID) throws
    /// Finds or makes the tag named `name` (as `createTag`) and adds it to the recording, in one save: the picker's
    /// "Add 'Client X'" row. Returns the tag's id.
    @discardableResult func addTag(named name: String, emoji: String?, toRecording recordingID: UUID) throws -> UUID
    /// Adds the tag to every listed recording in one save (Mac multi-select, drag onto a sidebar tag). Recordings that
    /// no longer exist (deleted by sync while selected) are skipped; the tag must exist.
    func addTag(_ tagID: UUID, toRecordings recordingIDs: [UUID]) throws
    /// Removes the tag from every listed recording in one save. Missing recordings are skipped.
    func removeTag(_ tagID: UUID, fromRecordings recordingIDs: [UUID]) throws

    // MARK: Tags on voices (V11, `voice-tags.md`)
    // The same tags recordings use. Tags never change who is recognised, suggested or auto-labelled.

    /// Sets the saved voice's tags. Every id new to the voice must name a tag on this device (`StoreError.notFound`
    /// otherwise); ids it already carries whose tag has not arrived yet are kept. An empty set is a real "no tags".
    /// Saves only when something changed.
    func setVoiceTags(profileID: UUID, tagIDs: Set<UUID>) throws
    /// Adds one tag to the saved voice (nothing when it already has it); the tag must exist.
    func addTag(_ tagID: UUID, toVoice profileID: UUID) throws
    /// Removes one tag from the saved voice (nothing when it does not have it).
    func removeTag(_ tagID: UUID, fromVoice profileID: UUID) throws
    /// Finds or makes the tag named `name` (as `createTag`) and adds it to the saved voice, in one save: the picker's
    /// "Add 'Client X'" row on a voice. Returns the tag's id.
    @discardableResult func addTag(named name: String, emoji: String?, toVoice profileID: UUID) throws -> UUID

    // MARK: Speakers and voices
    func nameSpeaker(recordingID: UUID, key: SpeakerKey, as target: NameTarget, remember: Bool) throws -> NameResult
    func confirmSuggestion(recordingID: UUID, key: SpeakerKey) throws -> NameResult
    func rejectSuggestion(recordingID: UUID, key: SpeakerKey) throws
    func reassignTurn(recordingID: UUID, turnID: UUID, to target: TurnTarget) throws
    /// Whole-speaker "Same as Speaker N": moves every turn, rolls back a wrong auto-label or name, removes the
    /// emptied speaker. One transaction.
    func moveAllTurns(recordingID: UUID, from source: SpeakerKey, to target: SpeakerKey) throws
    func setAutoLabel(profileID: UUID, _ on: Bool) throws
    func setIsMe(profileID: UUID?) throws                    // at most one profile is "me"
    func renameProfile(profileID: UUID, name: String) throws
    /// Sets the person's colour (redesign round 2, D4): `slot` is 0 to 11 (`SpeakerSlots.isValid`; slots 0 to 5 are the
    /// app icon's colours, `SpeakerPalette`), else `StoreError.invalidSlot`. The profile syncs like a rename; no
    /// recording is rewritten (speakers draw in their person's colour at display time, `SpeakerColours`). Saves only
    /// when it changed.
    func setProfileColour(profileID: UUID, slot: Int) throws
    func mergeProfiles(source: UUID, into target: UUID) throws
    func forgetProfile(_ profileID: UUID) throws              // keeps nameSnapshot on every speaker
    func addSample(profileID: UUID, fromSpeaker recordingSpeakerID: UUID) throws -> NameResult
    func sampleCandidates(for profileID: UUID) throws -> [SampleCandidate]
    /// Deletes one voice sample. A profile left with no sample on its model needs a new one.
    func removeSample(id: UUID) throws

    // MARK: Sample group labels
    /// Saves `text` (trimmed, cut to `GroupLabelText.maxLength`) as the group's label: updates the label the group
    /// shows (text, `editedAt`, and the anchor, to the group's members now) or inserts one. Empty text removes the
    /// shown label (nothing when there is none). Never touches another label, contenders included. Returns the saved
    /// label's id, nil when nothing is saved. Throws `StoreError.groupChanged` unless a group with `ref.key` exists
    /// now on `ref.channel` with the same members and the same shown label.
    @discardableResult func setGroupLabel(_ ref: SampleGroupRef, text: String) throws -> UUID?
    /// Deletes the label the group shows, and only that one. Same `StoreError.groupChanged` check.
    func removeGroupLabel(_ ref: SampleGroupRef) throws

    // MARK: Dictation words
    /// The word list for display: by text, case-insensitively, then by key.
    func dictationWords() throws -> [DictationWordItem]
    /// Adds `text`, trimmed, as a word. Returns the word as stored: the one already listed when its key
    /// (`DictationWordRules.key`) is, which nothing changes. Throws `DictationWordError` (`.empty`, `.multipleLines`,
    /// `.tooLong`, or `.listFull` for a new word when the list holds `DictationWordRules.maxWords`).
    @discardableResult func addDictationWord(_ text: String) throws -> DictationWordItem
    /// Deletes the word; nothing when it is gone.
    func deleteDictationWord(id: UUID) throws
    /// Learns from the user fixing a dictated `heard` to `meant`: adds `meant` when its key is not listed, then `heard`
    /// as its newest alias, unless `heard` has `meant`'s key, is already one of its aliases, or is not one word of at
    /// most `DictationWordRules.maxLength` characters. A ninth alias drops the oldest. The clock is read once, for the
    /// new word's dates and the alias's time (`LearnedFix.learnedAt`). Throws `DictationWordError` for an invalid
    /// `meant`, or `.listFull` when `meant` is new and the list is full; nothing changes then.
    @discardableResult func learnDictationFix(heard: String, meant: String) throws -> LearnedFix
    /// The Undo of one learned fix: takes back only what the fix wrote, and only while it is unchanged, so a word or a
    /// form another device had (merged in by sync since) stays. In order: nothing when the word is gone (Undo never
    /// adds a word back); the learned alias is removed only while the word has it (by key) with the fix's time, to the
    /// millisecond as sync stores it; each alias the fix pushed out goes back with its own time, in its place among
    /// the others (oldest first), unless the word has it again, with no trimming, so a word that had more than
    /// `DictationWordRules.maxAliasesPerWord` gets them all back; and a word the fix added is deleted only while its
    /// `createdAt` is still the fix's time (to the millisecond) and it has no alias left. Ends in at most one save.
    func undoLearnedFix(_ fix: LearnedFix) throws
    /// The word list as the speech engine takes it, in display order, each word's aliases oldest first.
    func dictationVocabulary() throws -> [VocabularyTerm]

    // MARK: Spaces (V11, `spaces.md`; `LibraryStore+Spaces.swift`, tranche 1.3)
    /// Creates a space (a `Folder` of kind space) named `name` (1 to 40 characters after trimming; a tag's or another
    /// space's name refused, `StoreError.invalidName`), last in space order. Returns its id.
    @discardableResult func createSpace(name: String) throws -> UUID
    /// Renames a space under the tag name rules.
    func renameSpace(id: UUID, name: String) throws
    /// Puts the spaces in this order (`spaceOrder` 0, 1, 2…); ids that name no space are skipped.
    func reorderSpaces(_ ids: [UUID]) throws
    /// Deletes a space: its recordings stay, with no space and `spaceSetByHand` cleared; its id leaves every voice's
    /// `tagIDs`; its share rules are deleted (the caller confirms first); the `Folder` goes. One save.
    func deleteSpace(id: UUID) throws
    /// Puts a recording in a space (nil = in no space), by the user (`byHand`) or by filing (`Recording.setSpace`).
    func setSpace(_ spaceID: UUID?, for recordingID: UUID, byHand: Bool) throws
    /// The voices in a space: exactly these profiles carry its id in `VoiceProfile.tagIDs`.
    func setPeople(_ profileIDs: Set<UUID>, inSpace spaceID: UUID) throws
    /// A space's rules (`Folder.spaceRules`).
    func setRules(_ rules: SpaceRules, forSpace spaceID: UUID) throws
    /// The spaces in switcher order (`Spaces.ordered`).
    func spaces() throws -> [Tag]
    /// Recordings and people per space, by space id.
    func spaceCounts() throws -> [UUID: SpaceCounts]
    /// Library recordings in no space (Manage Spaces' "No space").
    func noSpaceCount() throws -> Int

    // MARK: Discard Voice (V11, `people.md`; `LibraryStore+Discard.swift`, tranche 1.6)
    /// Discards one recording's speaker: keeps "Speaker N", clears its suggestion, learns nothing. Returns what Undo
    /// needs.
    @discardableResult func discardSpeaker(recordingID: UUID, key: SpeakerKey) throws -> DiscardedVoice
    /// Undoes a discard: clears it (`RecordingSpeaker.undoDiscard()`) and restores the suggestion it had.
    func undoDiscardSpeaker(_ discarded: DiscardedVoice) throws

    // MARK: Sections and tag descriptions (V13, `tag-sections.md`; `LibraryStore+Sections.swift`)
    /// Starts a section at `start` seconds, by hand, titled `title` (trimmed; empty is allowed and shows as the
    /// section's time). A section already starting there is renamed instead. Returns its id.
    @discardableResult func addSection(recordingID: UUID, start: Double, title: String) throws -> UUID
    /// Changes a section's title and/or tags (ordinary tags only, at most `RecordingSections.maxTags`); it becomes a
    /// section made by hand, so the AI never changes it.
    func updateSection(recordingID: UUID, sectionID: UUID, title: String?, tagIDs: [UUID]?) throws
    /// Removes one section; the turns join the section before it.
    func removeSection(recordingID: UUID, sectionID: UUID) throws
    /// Removes every section; the AI does not look again by itself.
    func removeAllSections(recordingID: UUID) throws
    /// Writes the sections the AI found, keeping every section made by hand (an AI section starting within
    /// `RecordingSections.minAISectionSeconds` of one is dropped). Marks the recording looked at.
    func applyFoundSections(recordingID: UUID, found: [RecordingSection], foundBy: String) throws
    /// A tag's description typed by the user (trimmed, at most `TagDescription.maxLength`); empty clears it, and the AI
    /// does not write one again until the user asks.
    func setTagDescription(id: UUID, text: String) throws
    /// A tag's description written by the AI from `basedOn` recordings. Writes nothing over one typed by the user
    /// unless `replacingHand` (the user's Rewrite). Returns whether it wrote.
    @discardableResult func writeTagDescriptionByAI(id: UUID, text: String, basedOn: Int, replacingHand: Bool) throws -> Bool

    // MARK: Diagnostics
    /// JSON of match scores and decisions for tuning: no names, titles, text or vectors.
    func matchingLog() throws -> String
}

public extension LibraryStoring {
    // Test doubles keep no sections or descriptions.
    @discardableResult func addSection(recordingID: UUID, start: Double, title: String) throws -> UUID {
        throw StoreError.notImplemented("sections")
    }
    func updateSection(recordingID: UUID, sectionID: UUID, title: String?, tagIDs: [UUID]?) throws {
        throw StoreError.notImplemented("sections")
    }
    func removeSection(recordingID: UUID, sectionID: UUID) throws { throw StoreError.notImplemented("sections") }
    func removeAllSections(recordingID: UUID) throws { throw StoreError.notImplemented("sections") }
    func applyFoundSections(recordingID: UUID, found: [RecordingSection], foundBy: String) throws {
        throw StoreError.notImplemented("sections")
    }
    func setTagDescription(id: UUID, text: String) throws { throw StoreError.notImplemented("descriptions") }
    @discardableResult func writeTagDescriptionByAI(id: UUID, text: String, basedOn: Int, replacingHand: Bool) throws -> Bool {
        throw StoreError.notImplemented("descriptions")
    }

    /// `createTag(name:emoji:)` with no emoji of its own beyond one typed in `name`.
    @discardableResult func createTag(name: String) throws -> UUID { try createTag(name: name, emoji: nil) }

    /// `addTag(named:emoji:toRecording:)` with no emoji of its own beyond one typed in `name`.
    @discardableResult func addTag(named name: String, toRecording recordingID: UUID) throws -> UUID {
        try addTag(named: name, emoji: nil, toRecording: recordingID)
    }

    /// A microphone recording (or an import).
    func createRecording(id: UUID, createdAt: Date, audioFileName: String, source: RecordingSource) throws {
        try createRecording(id: id, createdAt: createdAt, audioFileName: audioFileName, source: source,
                            captureSources: .microphone)
    }

    /// Applies decisions without traces.
    func applyMatches(id: UUID, decisions: [SpeakerKey: MatchDecision], policy: MatchPolicy) throws -> ProcessingOutcome {
        try applyMatches(id: id, decisions: decisions, traces: [:], policy: policy)
    }

    /// Stores that keep no downloaded audio (test doubles) have nothing to adopt.
    @discardableResult func adoptStrayDownloads() throws -> Int { 0 }

    /// Stores that do not keep labels (test doubles) throw.
    @discardableResult func setGroupLabel(_ ref: SampleGroupRef, text: String) throws -> UUID? {
        throw StoreError.notImplemented("setGroupLabel")
    }
    func removeGroupLabel(_ ref: SampleGroupRef) throws {
        throw StoreError.notImplemented("removeGroupLabel")
    }

    /// Stores that do not keep tags on voices (test doubles) throw.
    func setVoiceTags(profileID: UUID, tagIDs: Set<UUID>) throws { throw StoreError.notImplemented("setVoiceTags") }
    func addTag(_ tagID: UUID, toVoice profileID: UUID) throws { throw StoreError.notImplemented("addTag(toVoice:)") }
    func removeTag(_ tagID: UUID, fromVoice profileID: UUID) throws {
        throw StoreError.notImplemented("removeTag(fromVoice:)")
    }
    @discardableResult func addTag(named name: String, emoji: String?, toVoice profileID: UUID) throws -> UUID {
        throw StoreError.notImplemented("addTag(named:toVoice:)")
    }

    /// Stores that do not keep a word list (test doubles) throw.
    func dictationWords() throws -> [DictationWordItem] { throw StoreError.notImplemented("dictationWords") }
    @discardableResult func addDictationWord(_ text: String) throws -> DictationWordItem {
        throw StoreError.notImplemented("addDictationWord")
    }
    func deleteDictationWord(id: UUID) throws { throw StoreError.notImplemented("deleteDictationWord") }
    @discardableResult func learnDictationFix(heard: String, meant: String) throws -> LearnedFix {
        throw StoreError.notImplemented("learnDictationFix")
    }
    func undoLearnedFix(_ fix: LearnedFix) throws { throw StoreError.notImplemented("undoLearnedFix") }
    func dictationVocabulary() throws -> [VocabularyTerm] { throw StoreError.notImplemented("dictationVocabulary") }

    // Spaces and Discard Voice (redesign skeleton): stores other than `LibraryStore` (test spies) need not implement
    // them.
    @discardableResult func createSpace(name: String) throws -> UUID { throw StoreError.notImplemented("createSpace") }
    func renameSpace(id: UUID, name: String) throws { throw StoreError.notImplemented("renameSpace") }
    func reorderSpaces(_ ids: [UUID]) throws { throw StoreError.notImplemented("reorderSpaces") }
    func deleteSpace(id: UUID) throws { throw StoreError.notImplemented("deleteSpace") }
    func setSpace(_ spaceID: UUID?, for recordingID: UUID, byHand: Bool) throws {
        throw StoreError.notImplemented("setSpace")
    }
    func setPeople(_ profileIDs: Set<UUID>, inSpace spaceID: UUID) throws {
        throw StoreError.notImplemented("setPeople(inSpace:)")
    }
    func setRules(_ rules: SpaceRules, forSpace spaceID: UUID) throws {
        throw StoreError.notImplemented("setRules(forSpace:)")
    }
    func spaces() throws -> [Tag] { [] }
    func spaceCounts() throws -> [UUID: SpaceCounts] { [:] }
    func noSpaceCount() throws -> Int { 0 }
    /// Moves a recording to a space (nil = no space) as the user's choice: `setSpace(_:for:byHand: true)`.
    func moveRecording(_ recordingID: UUID, toSpace spaceID: UUID?) throws {
        try setSpace(spaceID, for: recordingID, byHand: true)
    }
    @discardableResult func discardSpeaker(recordingID: UUID, key: SpeakerKey) throws -> DiscardedVoice {
        throw StoreError.notImplemented("discardSpeaker")
    }
    func undoDiscardSpeaker(_ discarded: DiscardedVoice) throws { throw StoreError.notImplemented("undoDiscardSpeaker") }
}
