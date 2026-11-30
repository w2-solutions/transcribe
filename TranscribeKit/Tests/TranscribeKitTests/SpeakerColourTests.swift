import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A person's colour (redesign round 2, D4): `VoiceProfile.colourSlot` set from 12 swatches, drawn by every speaker
/// named or auto-labelled as them, resolved at display time so no recording is rewritten. On the `library` seed:
/// Liam 0, Karan 1; C has Liam (named, own slot 0) and an unnamed S2 (own slot 1).
@Suite("Speaker colours")
@MainActor
struct SpeakerColourTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    @Test func setProfileColourValidatesAndSavesOnlyAChange() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setProfileColour(profileID: ID.liam, slot: 9)
        #expect(try h.store.profile(ID.liam).colourSlot == 9)
        for bad in [-1, 12, 99] {
            #expect(throws: StoreError.invalidSlot(bad)) { try h.store.setProfileColour(profileID: ID.liam, slot: bad) }
        }
        #expect(try h.store.profile(ID.liam).colourSlot == 9)
        #expect(throws: StoreError.self) { try h.store.setProfileColour(profileID: UUID(), slot: 3) }
        let detector = ChangeDetector(store: h.store, clock: .frozen(Seeds.Dates.d))
        detector.startObserving()
        defer { detector.stopObserving() }
        try h.store.setProfileColour(profileID: ID.liam, slot: 9)
        #expect(!detector.hasCollected, "the same colour saves nothing")
    }

    /// The colour shows wherever the person is named; an unnamed speaker drawn in it moves; nothing stored changes.
    @Test func everyFeatureModelDrawsThePersonsColour() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let c = try h.recording(ID.recordingC)
        let stored = try h.context.fetch(FetchDescriptor<RecordingSpeaker>()).map { ($0.id, $0.colourSlot) }
        try h.store.setProfileColour(profileID: ID.liam, slot: 1)

        #expect(c.displaySlots == ["S1": 1, "S2": 0])
        let state = TranscriptViewState(recording: c, document: c.transcript, profileNames: [:])
        #expect(state.speakers.map(\.slot) == [1, 0])
        let a = try h.recording(ID.recordingA)
        // A: Liam auto-labelled takes 1; Karan, also 1, is a person too and keeps his colour.
        #expect(TranscriptViewState(recording: a, document: a.transcript, profileNames: [:]).speakers.map(\.slot) == [1, 1])

        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        let voices = VoicesListModel(profiles: profiles, recordings: recordings)
        #expect(voices.saved.first { $0.id == ID.liam }?.slot == 1)
        #expect(voices.waiting.first { $0.recordingID == ID.recordingC }?.slot == 0)

        let naming = NameSpeakerModel(recording: c, key: "S2", mode: .name, profiles: profiles)
        #expect(naming.subject.slot == 0)
        #expect(naming.profiles.first { $0.id == ID.liam }?.slot == 1)
        let correcting = NameSpeakerModel(recording: c, key: "S2", mode: .correct(turnID: nil), profiles: profiles)
        #expect(correcting.subject.slot == 0)

        // Resolved at display time only: no speaker's stored slot changed.
        let after = try h.context.fetch(FetchDescriptor<RecordingSpeaker>()).map { ($0.id, $0.colourSlot) }
        #expect(Dictionary(uniqueKeysWithValues: after) == Dictionary(uniqueKeysWithValues: stored))
    }

    @Test func aChosenExtraColourIsDrawnAsIs() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setProfileColour(profileID: ID.liam, slot: 7)
        let c = try h.recording(ID.recordingC)
        #expect(c.displaySlots == ["S1": 7, "S2": 1])
        #expect(try #require(c.speaker("S1")).displaySlot == 7)
    }

    /// Naming a new person gives them one of the icon's six colours, never a chosen extra one, even when the speaker
    /// was drawn in one.
    @Test func aNewPersonGetsADefaultSlot() throws {
        let h = try seeded()
        defer { h.cleanup() }
        // Liam 0 and Karan 1 are owned; C's S2 (own slot 1) becomes Sam, in the lowest free one.
        let result = try h.store.nameSpeaker(recordingID: ID.recordingC, key: "S2", as: .newPerson(name: "Sam"), remember: true)
        let sam = try h.store.profile(try #require(result.profileID))
        #expect(SpeakerSlots.isDefault(sam.colourSlot) && sam.colourSlot == 2)
        #expect(try h.recording(ID.recordingC).displaySlots == ["S1": 0, "S2": 2])
        // With Liam on a chosen extra colour, the next new person still gets a default one.
        try h.store.setProfileColour(profileID: ID.liam, slot: 8)
        let next = try h.store.nameSpeaker(recordingID: ID.recordingC, key: "S2", as: .newPerson(name: "Sue"), remember: true)
        #expect(SpeakerSlots.isDefault(try h.store.profile(try #require(next.profileID)).colourSlot))
    }

    /// A speaker drawn away from its stored slot (a person's colour was changed to it) keeps the colour it was drawn in
    /// when it is named as a new person and nobody owns that colour (`ColourAssigner.slotForNewProfile`'s promise).
    @Test func aNewPersonKeepsTheColourTheSpeakerWasDrawnIn() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let c = try h.recording(ID.recordingC)
        // A third, unnamed speaker on slot 0, so C's S2 cannot move to 0 when Liam takes its slot.
        let s3 = RecordingSpeaker(key: "S3", ordinal: 3, colourSlot: 0)
        h.context.insert(s3)
        s3.recording = c
        try h.context.save()
        try h.store.setProfileColour(profileID: ID.liam, slot: 1)
        #expect(c.displaySlots == ["S1": 1, "S2": 2, "S3": 0])
        #expect(try #require(c.speaker("S2")).colourSlot == 1, "stored slot untouched")

        let result = try h.store.nameSpeaker(recordingID: ID.recordingC, key: "S2", as: .newPerson(name: "Sam"), remember: true)
        let sam = try h.store.profile(try #require(result.profileID))
        #expect(sam.colourSlot == 2, "drawn in 2 before naming, so Sam is 2 (not the lowest free, 0)")
        #expect(try h.recording(ID.recordingC).displaySlots == ["S1": 1, "S2": 2, "S3": 0])
    }

    @Test func everySpeakerAndProfileSlotTheStoreAssignsIsADefault() throws {
        let h = try seeded()
        defer { h.cleanup() }
        for s in try h.context.fetch(FetchDescriptor<RecordingSpeaker>()) where s.profile == nil {
            #expect(SpeakerSlots.isDefault(s.colourSlot))
        }
        for p in try h.context.fetch(FetchDescriptor<VoiceProfile>()) { #expect(SpeakerSlots.isDefault(p.colourSlot)) }
    }
}

extension SyncSuites {
    /// A person's colour syncs as a profile edit: one record queued (the profile, no recording), applied on the other
    /// device, where its speakers draw in it.
    @Suite("Sync: person's colour")
    @MainActor
    struct SyncProfileColourTests {
        @Test func aColourChangeQueuesOnlyTheProfileAndReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try t.a.store.setProfileColour(profileID: t.karan, slot: 10)
            let outcome = try t.a.sync.detector.flush()
            #expect(outcome.saves == [SyncRecordID(type: .profile, entityID: t.karan)])
            #expect(outcome.deletes.isEmpty)
            await t.settleBoth()
            #expect(t.b.profile(named: "Karan")?.colourSlot == 10)
            let r1 = try #require(t.b.recording(t.r1))
            #expect(r1.displaySlots["S1"] == 10)
            #expect(t.b.pending == 0 && t.a.pending == 0)
            expectConverged(t.devices)
        }
    }
}
