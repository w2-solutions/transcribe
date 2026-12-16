import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The Name sheet's redesign (`people.md` "Name a speaker", `NameSpeakerModel+Redesign.swift`): Discard Voice, the
/// saved voices' order and the Listen card's line without audio.
@Suite("NameSpeakerRedesign")
@MainActor
struct NameSpeakerRedesignTests {
    private func model(_ h: WP3Harness, _ recordingID: UUID, _ key: SpeakerKey,
                       mode: NameSpeakerModel.Mode = .name) throws -> NameSpeakerModel {
        NameSpeakerModel(recording: try h.recording(recordingID), key: key, mode: mode,
                         profiles: try h.context.fetch(FetchDescriptor<VoiceProfile>()), platform: .iPhone)
    }

    // MARK: Discard Voice

    @Test func discardIsOfferedOnlyForAWholeVoiceWithoutAName() {
        typealias M = NameSpeakerModel
        #expect(M.offersDiscard(mode: .name, label: .unnamed, hasName: false, isDiscarded: false))
        #expect(M.offersDiscard(mode: .name, label: .suggested, hasName: false, isDiscarded: false))
        // "Who said this?" corrects a turn or a label: never a discard.
        #expect(!M.offersDiscard(mode: .correct(turnID: nil), label: .unnamed, hasName: false, isDiscarded: false))
        #expect(!M.offersDiscard(mode: .correct(turnID: UUID()), label: .unnamed, hasName: false, isDiscarded: false))
        // Named, auto-labelled, a name kept as text, or discarded already.
        #expect(!M.offersDiscard(mode: .name, label: .named, hasName: true, isDiscarded: false))
        #expect(!M.offersDiscard(mode: .name, label: .autoLabelled, hasName: true, isDiscarded: false))
        #expect(!M.offersDiscard(mode: .name, label: .unnamed, hasName: true, isDiscarded: false))
        #expect(!M.offersDiscard(mode: .name, label: .unnamed, hasName: false, isDiscarded: true))
    }

    @Test func discardWordsQuoteTheSpeaker() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.twoSpeakersUnnamed)
        let m = try model(h, Seeds.ID.recordingB, "S2")
        #expect(m.discardNote
                == "Discard keeps \u{201C}Speaker 2\u{201D} in this transcript, learns nothing and never asks about this voice again.")
        #expect(NameSpeakerCopy.discardedToast("Speaker 3") == "Discarded \u{201C}Speaker 3\u{201D}")
        #expect(NameSpeakerCopy.discardTitle == "Discard Voice" && NameSpeakerCopy.undoSeconds == 5)
        #expect(m.offersDiscard(hasName: false, isDiscarded: false))
    }

    @Test func discardingAnUnnamedVoiceKeepsSpeakerNAndLearnsNothing() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.twoSpeakersUnnamed)
        let samples = try h.count(VoiceSample.self), negatives = try h.count(VoiceNegative.self)
        let m = try model(h, Seeds.ID.recordingB, "S2")

        let undo = try m.discard(using: h.store)
        #expect(undo.voice == DiscardedVoice(recordingID: Seeds.ID.recordingB, key: "S2"))
        #expect(undo.speakerName == "Speaker 2" && undo.toast == "Discarded \u{201C}Speaker 2\u{201D}")
        let s2 = try #require(try h.recording(Seeds.ID.recordingB).speaker("S2"))
        #expect(s2.isDiscarded && s2.label == .unnamed && s2.displayName == "Speaker 2")
        #expect(try h.count(VoiceSample.self) == samples)
        #expect(try h.count(VoiceNegative.self) == negatives)
        // The sheet's walk moves past it: it no longer needs a name.
        let needing = try h.recording(Seeds.ID.recordingB).speakersNeedingName.map(\.key)
        #expect(!needing.contains("S2"))
    }

    @Test func discardingASuggestedVoiceHandsBackTheSuggestionForUndo() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.askKaran)
        let m = try model(h, Seeds.ID.recordingD, "S2")
        #expect(m.offersDiscard(hasName: false, isDiscarded: false))

        let undo = try m.discard(using: h.store)
        #expect(undo.voice.suggestedProfileID == Seeds.ID.karan && undo.voice.matchScore == 0.47)
        try h.store.undoDiscardSpeaker(undo.voice)
        let s2 = try #require(try h.recording(Seeds.ID.recordingD).speaker("S2"))
        #expect(!s2.isDiscarded && s2.label == .suggested && s2.suggestedProfileID == Seeds.ID.karan)
    }

    @Test func discardingANamedVoiceFailsWithAPlainMessage() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.twoSpeakersUnnamed)
        let m = try model(h, Seeds.ID.recordingB, "S2")
        // Named on another device (or in another window) after the sheet opened.
        _ = try h.store.nameSpeaker(recordingID: Seeds.ID.recordingB, key: "S2", as: .newPerson(name: "Mei"), remember: false)
        var caught: (any Error)?
        do { try m.discard(using: h.store) } catch { caught = error }
        let error = try #require(caught)
        #expect(NameSpeakerCopy.discardMessage(for: error) == "This voice has a name now, so it can't be discarded.")
        #expect(NameSpeakerCopy.discardMessage(for: StoreError.notFound("x")) == "This recording or voice no longer exists.")
        #expect(NameSpeakerCopy.discardMessage(for: StoreError.notImplemented("x"))
                == "Couldn't discard this voice. Please try again.")
    }

    // MARK: Saved voices

    @Test func savedVoicesPutTheSuggestionFirstThenRecentThenYouLast() {
        typealias Option = NameSpeakerModel.ProfileOption
        let me = Option(id: UUID(), name: "Liam", slot: 3, isMe: true)
        let priya = Option(id: UUID(), name: "Priya", slot: 2, isMe: false)
        let karan = Option(id: UUID(), name: "Karan", slot: 0, isMe: false)
        let sam = Option(id: UUID(), name: "Sam", slot: 1, isMe: false)
        let mei = Option(id: UUID(), name: "Mei", slot: 6, isMe: false)
        let ann = Option(id: UUID(), name: "Ann", slot: 7, isMe: false)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let heard: [UUID: Date] = [me.id: now, karan.id: now.addingTimeInterval(-60), sam.id: now.addingTimeInterval(-120),
                                   mei.id: now.addingTimeInterval(-120), priya.id: now.addingTimeInterval(-9_000)]
        let order = NameSpeakerModel.sheetOrder([me, ann, mei, sam, karan, priya], suggested: priya.id, lastHeard: heard)
        // Mei and Sam were last heard at the same time: by name. Ann was never heard: after them. You: last.
        #expect(order.map(\.name) == ["Priya", "Karan", "Mei", "Sam", "Ann", "Liam"])
        let plain = NameSpeakerModel.sheetOrder([me, ann, karan], suggested: nil, lastHeard: [:])
        #expect(plain.map(\.name) == ["Ann", "Karan", "Liam"])
    }

    @Test func theSheetOrdersItsOwnVoicesWithTheSuggestionFirst() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.askKaran)
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        let heard = NameSpeakerModel.lastHeard(profiles)
        // Each voice's date is the newest recording one of its speakers is in.
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        for profile in profiles {
            let expected = recordings.filter { r in r.speakers.contains { $0.profile?.id == profile.id } }
                .map(\.createdAt).max()
            #expect(heard[profile.id] == expected)
        }
        let m = try model(h, Seeds.ID.recordingD, "S2")
        let order = m.savedVoicesInSheetOrder(lastHeard: heard)
        #expect(order.first?.id == Seeds.ID.karan)
        #expect(order.last?.isMe == true)
    }

    // MARK: Listen without audio

    @Test func theListenLineSaysWhereTheAudioIs() {
        let copy = DeviceCopy(platform: .iPhone, syncOn: true)
        let inICloud = "Audio is in iCloud. It plays once it's downloaded."
        #expect(NameSpeakerCopy.audioLine(.local, copy: copy) == nil)
        #expect(NameSpeakerCopy.audioLine(.inICloud(bytes: 14_000_000, wait: .network), copy: copy) == inICloud)
        #expect(NameSpeakerCopy.audioLine(.downloading(fraction: 0.4), copy: copy) == inICloud)
        #expect(NameSpeakerCopy.audioLine(.failed(bytes: 1), copy: copy) == inICloud)
        // Anything else reads as the transcript's audio banner.
        for state: RecordingAudioState in [.notInICloud(channel: "mac"), .syncAudioOffHere(inICloud: true, channel: nil),
                                           .syncOffHere(channel: "mac"), .needsUpdate, .checking] {
            #expect(NameSpeakerCopy.audioLine(state, copy: copy) == copy.audioBanner(state)?.text)
            #expect(NameSpeakerCopy.audioLine(state, copy: copy) != nil)
        }
    }
}
