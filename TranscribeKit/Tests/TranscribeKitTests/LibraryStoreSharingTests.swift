import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The sharing store API (schema V9, `sharing.md`): people, share rules and their effective levels, duplicate rules,
/// inactive rules, the explicit deletes that go with a person, a recording or a tag, rules following a tag's name, and
/// the recipient's own summaries. Runs on the `library` seed: Work (oldest), Personal, Ideas; A tagged Work, B Work
/// and Ideas, C untagged.
@Suite("Sharing: store")
@MainActor
struct LibraryStoreSharingTests {
    typealias ID = Seeds.ID
    /// The seed's tag names' keys ("💼 Work", "💡 Ideas"): the emoji is part of `Folder.nameKey`.
    static let workKey = Folder.nameKey("💼 Work"), ideasKey = Folder.nameKey("💡 Ideas")

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func count<T: PersistentModel>(_ h: WP3Harness, _ type: T.Type) throws -> Int {
        try h.context.fetchCount(FetchDescriptor<T>())
    }

    /// A rule written as another device (or an older or newer build) would leave it, straight into the store.
    @discardableResult
    func insertRule(_ h: WP3Harness, person: UUID, kind: String = ShareTarget.Kind.tag.rawValue, target: UUID,
                    key: String? = nil, level: String = ShareLevel.transcript.rawValue,
                    createdAt: Date = Seeds.Dates.d) throws -> ShareRule {
        let r = ShareRule(personID: person, targetKindRaw: kind, targetID: target, tagNameKey: key, levelRaw: level,
                          createdAt: createdAt)
        h.context.insert(r)
        try h.context.save()
        return r
    }

    // MARK: People

    @Test func peopleNamesAreTrimmedOneLineAndLimited() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "  Sam\n  Lee ", senderName: " Liam ")
        let person = try h.store.person(sam)
        #expect(person.label == "Sam Lee" && person.senderName == "Liam")
        for bad in ["", "   ", String(repeating: "a", count: LibraryStore.maxShareNameLength + 1)] {
            #expect(throws: StoreError.invalidName) { try h.store.createPerson(label: bad, senderName: "Liam") }
            #expect(throws: StoreError.invalidName) { try h.store.createPerson(label: "Priya", senderName: bad) }
            #expect(throws: StoreError.invalidName) { try h.store.renamePerson(id: sam, label: bad) }
        }
        _ = try h.store.createPerson(label: String(repeating: "a", count: LibraryStore.maxShareNameLength), senderName: "L")
        try h.store.renamePerson(id: sam, label: "Samuel")
        try h.store.setSenderName(personID: sam, "Liam W")
        #expect(try h.store.person(sam).label == "Samuel" && h.store.person(sam).senderName == "Liam W")
        #expect(try h.store.people().count == 2)
        #expect(throws: StoreError.self) { try h.store.renamePerson(id: UUID(), label: "Nobody") }
    }

    // MARK: Effective levels

    /// Each person gets a recording at the highest of their rules on it or on any of its tags; a recording with no
    /// rule, and a person with none, get nothing.
    @Test func effectiveSharesTakeTheHighestRule() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        _ = try h.store.createPerson(label: "Nobody", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .transcript)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .audio)
        try h.store.setShare(personID: priya, target: .tag(ID.tagIdeas), level: .summary)

        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [sam: .summary])
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB) == [sam: .audio, priya: .summary])
        #expect(try h.store.effectiveShares(recordingID: ID.recordingC) == [:])
        #expect(try h.store.effectiveShares(recordingID: UUID()) == [:])

        // Lowering the recording's own rule leaves the tag's higher level in force.
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .summary)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB)[sam] == .transcript)
        // Untagging drops what the tag gave.
        try h.store.removeTag(ID.tagIdeas, fromRecording: ID.recordingB)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB) == [sam: .summary])
        #expect(ShareLevel.summary < .transcript && ShareLevel.transcript < .audio)
        #expect(!ShareLevel.summary.includesTranscript && ShareLevel.transcript.includesTranscript && ShareLevel.audio.includesAudio)
    }

    /// Only ready recordings are shared: one that is processing again has no shares until it is ready.
    @Test func aRecordingThatIsNotReadyHasNoShares() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: .transcript)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingC) == [sam: .transcript])
        try h.recording(ID.recordingC).stage = .queued
        #expect(try h.store.effectiveShares(recordingID: ID.recordingC) == [:])
        try h.recording(ID.recordingC).stage = .ready
        #expect(try h.store.effectiveShares(recordingID: ID.recordingC) == [sam: .transcript])
    }

    /// Two devices that shared the same thing at once leave two rules: the higher level counts once; setting a level
    /// writes it into both, and Not Shared deletes both.
    @Test func duplicateRulesCountOnceAndMoveTogether() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try insertRule(h, person: sam, target: ID.tagWork, key: Self.workKey, level: ShareLevel.summary.rawValue)
        try insertRule(h, person: sam, target: ID.tagWork, key: Self.workKey, level: ShareLevel.transcript.rawValue)
        #expect(try h.store.activeShareRules().count == 2)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [sam: .transcript])

        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        #expect(try h.store.shareRules().map(\.level) == [.summary, .summary])
        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [sam: .summary])

        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: nil)
        #expect(try count(h, ShareRule.self) == 0)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [:])
        // A new share is one rule with the tag's name key.
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .audio)
        let rules = try h.store.shareRules()
        #expect(rules.count == 1 && rules[0].tagNameKey == Self.workKey && rules[0].level == .audio)
    }

    /// A rule whose person, recording or tag is missing, or whose level or kind this build does not know, is inactive:
    /// it shares nothing here and is kept as it is (never deleted, never rewritten).
    @Test func inactiveRulesShareNothingAndAreKept() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try insertRule(h, person: UUID(), target: ID.tagWork, key: Self.workKey)                       // person not arrived
        try insertRule(h, person: sam, kind: "recording", target: UUID())                         // recording missing
        try insertRule(h, person: sam, target: UUID())                                            // tag missing, no key
        try insertRule(h, person: sam, target: ID.tagWork, key: Self.workKey, level: "everything")      // a newer level
        try insertRule(h, person: sam, kind: "folderAndChildren", target: ID.tagWork)              // a newer kind
        #expect(try h.store.activeShareRules().isEmpty)
        for r in [ID.recordingA, ID.recordingB, ID.recordingC] {
            #expect(try h.store.effectiveShares(recordingID: r) == [:])
        }
        let before = try h.store.shareRules().map { [$0.levelRaw, $0.targetKindRaw, $0.targetID.uuidString] }
        #expect(try !h.store.repairShareRules())
        #expect(try h.store.shareRules().map { [$0.levelRaw, $0.targetKindRaw, $0.targetID.uuidString] } == before)
        #expect(throws: StoreError.self) { try h.store.setShare(personID: UUID(), target: .tag(ID.tagWork), level: .summary) }
        #expect(throws: StoreError.self) { try h.store.setShare(personID: sam, target: .tag(UUID()), level: .summary) }
        #expect(throws: StoreError.self) { try h.store.setShare(personID: sam, target: .recording(UUID()), level: .summary) }
    }

    /// A tag rule whose tag is gone never resolves by its name key, even to a tag older than the rule that has that
    /// name now: such a tag may have been renamed onto the name of a deleted tag, and would then share what the user
    /// never chose (review 2026-12-04). A merge is settled when the loser's delete arrives (below). The rule stays
    /// inactive and the repair leaves it alone.
    @Test func aRuleWhoseTagIsGoneNeverResolvesByItsNameKey() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let gone = UUID()
        let rule = try insertRule(h, person: sam, target: gone, key: Folder.nameKey("Clients"),
                                  level: ShareLevel.audio.rawValue, createdAt: Seeds.Dates.d)
        // Ideas, made before the rule, is renamed to the deleted tag's name.
        try h.store.setTagEmoji(id: ID.tagIdeas, emoji: nil)
        try h.store.renameTag(id: ID.tagIdeas, name: "Clients")
        #expect(try Folder.nameKey(h.store.folder(ID.tagIdeas).name) == rule.tagNameKey)
        #expect(try h.store.activeShareRules().isEmpty)
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB) == [:])
        #expect(try !h.store.repairShareRules())
        #expect(rule.targetID == gone)
    }

    /// A tag another device deleted while its rules are here, with an older live tag of the same name: a same-name
    /// merge by a build that knows no rules. The rules move onto the survivor when the delete arrives, keeping their
    /// levels, so nobody loses a share.
    @Test func aTagDeletedElsewhereMovesItsRulesOntoAnOlderTagOfTheSameName() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        // A second "💡 ideas", newer than Ideas, as one arriving from another device would be.
        let loser = Folder(name: "💡 ideas", createdAt: Seeds.Dates.d)
        h.context.insert(loser)
        try h.context.save()
        try h.store.addTag(loser.id, toRecording: ID.recordingC)
        try h.store.setShare(personID: sam, target: .tag(loser.id), level: .audio)
        try h.store.setShare(personID: priya, target: .tag(loser.id), level: .summary)

        h.store.remoteDelete(.folder(loser))
        try h.context.save()
        let rules = try h.store.shareRules()
        #expect(rules.count == 2 && rules.allSatisfy { $0.targetID == ID.tagIdeas && $0.tagNameKey == Self.ideasKey })
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB) == [sam: .audio, priya: .summary])
    }

    /// A tag another device deleted while its rules are here, with no older tag of that name: it was really deleted
    /// (the rules had not reached that device). Its rules are deleted when the delete arrives, as `deleteTag` does, so
    /// a tag renamed or made with that name later finds nothing to bring back (review 2026-12-04). A newer tag of the
    /// name is no survivor either, and other rules stay.
    @Test func aTagDeletedElsewhereWithNoSurvivorTakesItsRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let clients = try h.store.createTag(name: "Clients", emoji: nil)
        try h.store.addTag(clients, toRecording: ID.recordingC)
        try h.store.setShare(personID: sam, target: .tag(clients), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        // A newer "clients", as a device that made one after would send it.
        let newer = Folder(name: "clients", createdAt: Seeds.Dates.d.addingTimeInterval(60))
        h.context.insert(newer)
        try h.context.save()

        h.store.remoteDelete(.folder(try h.store.folder(clients)))
        try h.context.save()
        #expect(try h.store.shareRules().compactMap(\.target) == [.tag(ID.tagWork)])
        #expect(try h.store.folder(newer.id).name == "clients", "a newer tag of the name is kept, and gets no rule")
        // Ideas (older than everything here) renamed to the name later shares nothing.
        try h.store.deleteTag(id: newer.id)
        try h.store.setTagEmoji(id: ID.tagIdeas, emoji: nil)
        try h.store.renameTag(id: ID.tagIdeas, name: "Clients")
        #expect(try Folder.nameKey(h.store.folder(ID.tagIdeas).name) == Folder.nameKey("Clients"))
        #expect(try h.store.effectiveShares(recordingID: ID.recordingB) == [sam: .summary], "Work's rule only")
        #expect(try h.store.activeShareRules().map(\.target) == [.tag(ID.tagWork)])
    }

    /// The name-key fallback finds only a merge survivor, which is older than the rule: a tag made after the rule,
    /// with the name the rule's deleted tag had, never brings a rule left behind back to life (review 2026-12-04). The
    /// rule stays inactive, the repair leaves it alone, and deleting the new tag leaves it too.
    @Test func aTagMadeAfterTheRuleNeverRevivesIt() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let early = Seeds.Dates.tagWork.addingTimeInterval(-60)   // before every seed tag
        let clients = try insertRule(h, person: sam, target: UUID(), key: Folder.nameKey("Clients"),
                                     level: ShareLevel.audio.rawValue, createdAt: early)
        let ideas = try insertRule(h, person: sam, target: UUID(), key: Self.ideasKey, createdAt: early)
        let tag = try h.store.createTag(name: "Clients", emoji: nil)   // made now, after both rules
        try h.store.addTag(tag, toRecording: ID.recordingC)
        let before = [clients.targetID, ideas.targetID]

        #expect(try h.store.activeShareRules().isEmpty)
        for r in [ID.recordingA, ID.recordingB, ID.recordingC] {
            #expect(try h.store.effectiveShares(recordingID: r) == [:])
        }
        #expect(try !h.store.repairShareRules())
        #expect([clients.targetID, ideas.targetID] == before)
        try h.store.deleteTag(id: tag)
        #expect(try count(h, ShareRule.self) == 2)
    }

    // MARK: Explicit deletes

    @Test func deletingAPersonDeletesTheirRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: .audio)
        try h.store.setShare(personID: priya, target: .tag(ID.tagWork), level: .transcript)
        try h.store.deletePerson(id: sam)
        #expect(try h.store.people().map(\.id) == [priya])
        #expect(try h.store.shareRules().map(\.personID) == [priya])
        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [priya: .transcript])
    }

    /// Deleting a recording deletes the rules that share it on its own, not the tag rules that also reach it.
    @Test func deletingARecordingDeletesItsOwnRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingA), level: .audio)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.delete(id: ID.recordingA)
        #expect(Set(try h.store.shareRules().compactMap(\.target)) == [.recording(ID.recordingC), .tag(ID.tagWork)])
    }

    /// Deleting a tag deletes its rules and leaves the recordings' own rules. A rule of another tag that has not
    /// arrived here, with the same name key, is not this tag's and stays (inactive).
    @Test func deletingATagDeletesItsRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        let notArrived = UUID()
        try insertRule(h, person: sam, target: notArrived, key: Self.workKey)   // its tag is not here
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .summary)
        try h.store.deleteTag(id: ID.tagWork)
        #expect(Set(try h.store.shareRules().compactMap(\.target))
                == [.recording(ID.recordingB), .tag(ID.tagIdeas), .tag(notArrived)])
    }

    // MARK: Tags renamed and merged

    @Test func renamingATagUpdatesItsRulesNameKey() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.renameTag(id: ID.tagWork, name: "Clients")
        #expect(try h.store.shareRules().map(\.tagNameKey) == [Folder.nameKey(h.store.folder(ID.tagWork).name)])
        try h.store.setTagEmoji(id: ID.tagWork, emoji: "💼")
        let name = try h.store.folder(ID.tagWork).name
        let keys = try h.store.shareRules().map(\.tagNameKey)
        #expect(name.hasPrefix("💼") && keys == [Folder.nameKey(name)])
    }

    /// Renaming a tag onto a taken name merges it; its rules move onto the survivor, so nobody loses a share, and a
    /// person with rules on both gets the higher level.
    @Test func renamingOntoATakenNameMovesTheRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.setShare(personID: priya, target: .tag(ID.tagIdeas), level: .transcript)
        try h.store.renameTag(id: ID.tagIdeas, name: "work")   // Work is taken: Ideas merges into it
        let work = try h.store.folder(ID.tagWork)
        let key = Folder.nameKey(work.name)
        let rules = try h.store.shareRules()
        #expect(rules.count == 3 && rules.allSatisfy { $0.target == .tag(ID.tagWork) && $0.tagNameKey == key })
        #expect(try h.store.effectiveShares(recordingID: ID.recordingA) == [sam: .audio, priya: .transcript])
    }

    // MARK: Received summaries

    @Test func receivedSummariesAreACompareAndSetPerOwnerAndRecording() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let owner = String(repeating: "ab", count: 32), other = String(repeating: "cd", count: 32), rec = UUID()
        let by = RecordingSummary.Provenance(device: try #require(h.store.deviceRecordID), channel: CaptureChannel.iphone,
                                             provider: "apple", model: "apple.core3", inputs: "h1:1", promptVersion: 1,
                                             madeAt: Seeds.Dates.d, how: .asked)
        let first = RecordingSummary.ready(title: "First", overview: "One.", method: .structured, by: by)
        let second = RecordingSummary.ready(title: "Second", overview: "Two.", method: .structured, by: by)
        #expect(try h.store.writeReceivedSummary(first, ownerKey: owner, recordingID: rec, expected: nil))
        let stored = try #require(try h.store.receivedSummary(ownerKey: owner, recordingID: rec))
        #expect(stored.id == ReceivedSummaryID.id(ownerKey: owner, recordingID: rec) && stored.madeAt == Seeds.Dates.d)
        #expect(RecordingSummary.read(stored.summaryData) == .ready(first))
        // A stale expectation writes nothing.
        #expect(try !h.store.writeReceivedSummary(second, ownerKey: owner, recordingID: rec, expected: nil))
        #expect(try h.store.writeReceivedSummary(second, ownerKey: owner, recordingID: rec, expected: stored.summaryData))
        #expect(RecordingSummary.read(try h.store.receivedSummary(ownerKey: owner, recordingID: rec)?.summaryData) == .ready(second))
        // Another owner's recording with the same id is another summary.
        #expect(ReceivedSummaryID.id(ownerKey: other, recordingID: rec) != stored.id)
        #expect(try h.store.receivedSummary(ownerKey: other, recordingID: rec) == nil)
        try h.store.deleteReceivedSummary(ownerKey: owner, recordingID: rec)
        #expect(try count(h, ReceivedSummary.self) == 0)
        try h.store.deleteReceivedSummary(ownerKey: owner, recordingID: rec)   // nothing to delete
    }

    /// While the delete of an earlier summary of the same (owner, recording) is pending or parked, a new one is refused:
    /// its derived id is the deleted record's.
    @Test func aNewReceivedSummaryWaitsForItsDeleteToBeAcknowledged() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let owner = String(repeating: "ab", count: 32), rec = UUID()
        let by = RecordingSummary.Provenance(device: try #require(h.store.deviceRecordID), channel: CaptureChannel.iphone,
                                             provider: "apple", model: "apple.core3", inputs: "h1:1", promptVersion: 1,
                                             madeAt: Seeds.Dates.d, how: .asked)
        let summary = RecordingSummary.ready(title: "Mine", overview: "Mine.", method: .structured, by: by)
        let id = SyncRecordID(type: .receivedSummary, entityID: ReceivedSummaryID.id(ownerKey: owner, recordingID: rec))
        let row = SyncRecordState(recordName: id.recordName, type: .receivedSummary, entityID: id.entityID, now: Seeds.Dates.d)
        h.context.insert(row)
        for pending in [SyncPending.delete, .parkedDelete] {
            row.pending = pending
            #expect(h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec))
            #expect(try !h.store.writeReceivedSummary(summary, ownerKey: owner, recordingID: rec, expected: nil))
            #expect(try count(h, ReceivedSummary.self) == 0)
        }
        row.pending = .none
        #expect(!h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec))
        #expect(try h.store.writeReceivedSummary(summary, ownerKey: owner, recordingID: rec, expected: nil))
    }

    /// A delete the change detector has not marked (sync off, paused for an account change, or before the flush)
    /// never refuses a new summary, which may last for good (review 2026-12-04): the row keeps its system fields, so
    /// the new summary is an edit of the old record (`SyncSharePeopleTests` shows it reaching iCloud). Only while sync
    /// is paused for the mass-delete breaker, whose hold the user confirms or restores, is it refused. A row that never
    /// knew the server (made here, removed before it was sent) never refuses.
    @Test func anUnmarkedDeleteRefusesANewSummaryOnlyDuringAMassDeleteHold() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let owner = String(repeating: "ab", count: 32), rec = UUID()
        let by = RecordingSummary.Provenance(device: try #require(h.store.deviceRecordID), channel: CaptureChannel.iphone,
                                             provider: "apple", model: "apple.core3", inputs: "h1:1", promptVersion: 1,
                                             madeAt: Seeds.Dates.d, how: .asked)
        let first = RecordingSummary.ready(title: "First", overview: "One.", method: .structured, by: by)
        let again = RecordingSummary.ready(title: "Again", overview: "Two.", method: .structured, by: by)
        #expect(try h.store.writeReceivedSummary(first, ownerKey: owner, recordingID: rec, expected: nil))
        let id = SyncRecordID(type: .receivedSummary, entityID: ReceivedSummaryID.id(ownerKey: owner, recordingID: rec))
        let row = SyncRecordState(recordName: id.recordName, type: .receivedSummary, entityID: id.entityID, now: Seeds.Dates.d)
        row.systemFields = Data([1])   // acknowledged by the server
        h.context.insert(row)
        try h.context.save()
        #expect(!h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec), "the summary is still here")

        try h.store.deleteReceivedSummary(ownerKey: owner, recordingID: rec)
        #expect(row.pending == .none)
        let account = try #require(SyncCoordinator.accountRow(h.context, create: true))
        for reason in [nil, SyncPauseReason.accountChanged, .noAccount] {
            account.pausedReason = reason
            #expect(!h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec), "\(String(describing: reason))")
        }

        // Held by the mass-delete breaker: refused until the user confirms or restores.
        account.pausedReason = .massDelete
        #expect(h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec))
        #expect(try !h.store.writeReceivedSummary(again, ownerKey: owner, recordingID: rec, expected: nil))
        #expect(try count(h, ReceivedSummary.self) == 0)
        // A row that never knew the server is no delete, held or not.
        row.systemFields = nil
        row.baseHashes = [:]
        #expect(!h.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: rec))
        row.systemFields = Data([1])

        // Not paused: written over the unmarked delete, keeping the row's system fields (an edit of the old record).
        account.pausedReason = nil
        #expect(try h.store.writeReceivedSummary(again, ownerKey: owner, recordingID: rec, expected: nil))
        #expect(RecordingSummary.read(try h.store.receivedSummary(ownerKey: owner, recordingID: rec)?.summaryData) == .ready(again))
        #expect(row.systemFields == Data([1]))
    }
}
