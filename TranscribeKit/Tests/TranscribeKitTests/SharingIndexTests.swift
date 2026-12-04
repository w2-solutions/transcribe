import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// `SharingIndex` (`sharing-ui.md` "Kit types"): who each ready recording and tag is shared with, agreeing with the
/// store's `effectiveShares`; the `via` captions; and who loses a copy when the owner untags, deletes or merges. Runs on
/// the `library` seed: Work (oldest), Personal, Ideas; A tagged Work, B Work and Ideas, C untagged.
@Suite("Sharing UI: index")
@MainActor
struct SharingIndexTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func levels(_ badges: [ShareBadge]) -> [UUID: ShareLevel] {
        Dictionary(badges.map { ($0.personID, $0.level) }, uniquingKeysWith: { a, _ in a })
    }

    /// Random people, rules on tags and recordings (duplicates and levels mixed), random tags on recordings and a
    /// recording that is not ready: every recording's badges equal `effectiveShares`, seed after seed.
    @Test(arguments: 1...12)
    func agreesWithEffectiveSharesAcrossRandomRules(seed: UInt64) throws {
        let h = try seeded()
        defer { h.cleanup() }
        var rng = SeededRNG(seed: seed)
        let people = try (0..<3).map { try h.store.createPerson(label: "P\($0)", senderName: "Me") }
        let tags = [ID.tagWork, ID.tagPersonal, ID.tagIdeas]
        let recordings = try h.context.fetch(FetchDescriptor<Recording>()).map(\.id)
        for r in recordings where Bool.random(using: &rng) {
            try h.store.setTags(recordingID: r, tagIDs: Set(tags.filter { _ in Bool.random(using: &rng) }))
        }
        for _ in 0..<8 {
            let person = people.randomElement(using: &rng)!
            let target: ShareTarget = Bool.random(using: &rng)
                ? .tag(tags.randomElement(using: &rng)!) : .recording(recordings.randomElement(using: &rng)!)
            let level = ([nil] + ShareLevel.allCases.map { Optional($0) }).randomElement(using: &rng)!
            try h.store.setShare(personID: person, target: target, level: level)
        }
        // A duplicate rule, as two devices sharing at once leave it, and a recording that is not ready.
        h.context.insert(ShareRule(personID: people[0], targetKindRaw: "tag", targetID: ID.tagWork,
                                   tagNameKey: nil, levelRaw: ShareLevel.summary.rawValue, createdAt: Seeds.Dates.d))
        try h.recording(recordings[Int(seed) % recordings.count]).stage = .transcribing
        try h.context.save()

        let index = try SharingIndex.read(h.store)
        let all = index.make()
        for r in recordings {
            let expected = try h.store.effectiveShares(recordingID: r)
            #expect(levels(index.badges(recordingID: r)) == expected, "seed \(seed), recording \(r)")
            #expect(levels(all[r] ?? []) == expected)
        }
        #expect(index.peopleSharedWith == Set(all.values.flatMap { $0.map(\.personID) }).count)
    }

    /// A badge names its tags in display order with their levels, and the level of the rule on the recording itself.
    @Test func theViaListAndTheDirectLevel() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .transcript)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .summary)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .summary)
        let index = try SharingIndex.read(h.store)
        let b = try #require(index.badges(recordingID: ID.recordingB).first)
        #expect(b.name == "Sam" && b.level == .transcript && b.direct == .summary)
        #expect(b.via == [ShareVia(tagID: ID.tagIdeas, tagName: "💡 Ideas", level: .summary),
                          ShareVia(tagID: ID.tagWork, tagName: "💼 Work", level: .transcript)])
        let a = try #require(index.badges(recordingID: ID.recordingA).first)
        #expect(a.direct == nil && a.via.map(\.tagID) == [ID.tagWork])
        #expect(index.badges(recordingID: ID.recordingC).isEmpty)
        #expect(index.tagBadges()[ID.tagWork]?.map(\.level) == [.transcript])
        #expect(index.tagBadges()[ID.tagPersonal] == nil)
        let summary = try #require(index.personSummaries().first)
        #expect(summary.recordingCount == 2 && summary.tagNames == ["💡 Ideas", "💼 Work"])
        #expect(SharingCopy.personSubtitle(recordings: summary.recordingCount, tags: summary.tagNames)
                == "2 recordings · 💡 Ideas, 💼 Work")
    }

    @Test func aRecordingThatIsNotReadyHasNoBadge() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingA), level: .audio)
        try h.recording(ID.recordingA).stage = .separating
        try h.context.save()
        let index = try SharingIndex.read(h.store)
        #expect(index.badges(recordingID: ID.recordingA).isEmpty && index.make().isEmpty)
        #expect(index.peopleSharedWith == 0)
        #expect(index.affectedBy(deleting: [ID.recordingA]).isEmpty)
    }

    /// Untagging names who loses a copy or part of one, unless another rule keeps the level; deleting a recording
    /// names everyone with a copy; deleting a tag names those it alone shared with; a merge names the losing tag's
    /// people (the core moves their rules, so nobody loses anything).
    @Test func affectedByUntagDeleteAndMerge() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .transcript)
        try h.store.setShare(personID: priya, target: .tag(ID.tagWork), level: .summary)
        try h.store.setShare(personID: priya, target: .recording(ID.recordingB), level: .summary)
        let index = try SharingIndex.read(h.store)

        // A (Work only): both lose it. B (Work and Ideas): Sam drops to the transcript, Priya keeps hers by the
        // recording rule.
        let untag = index.affectedBy(untagging: ID.tagWork, from: [ID.recordingA, ID.recordingB, ID.recordingC])
        #expect(Set(untag) == [
            ShareLoss(personID: sam, name: "Sam", recordingID: ID.recordingA, from: .audio, to: nil),
            ShareLoss(personID: priya, name: "Priya", recordingID: ID.recordingA, from: .summary, to: nil),
            ShareLoss(personID: sam, name: "Sam", recordingID: ID.recordingB, from: .audio, to: .transcript),
        ])
        // People keep the store's order (oldest first, then by id: both were made at the same frozen time here).
        #expect(index.people(of: untag).map(\.id) == index.people.map(\.id))
        #expect(index.affectedBy(untagging: ID.tagPersonal, from: [ID.recordingA]).isEmpty, "A is not tagged Personal")

        let delete = index.affectedBy(deleting: [ID.recordingB])
        #expect(Set(delete.map(\.personID)) == [sam, priya] && delete.allSatisfy { $0.to == nil })
        #expect(index.affectedBy(deleting: [ID.recordingC]).isEmpty)

        #expect(Set(index.affectedBy(deletingTag: ID.tagIdeas)).isEmpty, "Work still gives Sam B at the audio level")
        #expect(index.affectedBy(deletingTag: ID.tagWork).count == 3)

        #expect(Set(index.affectedBy(merging: ID.tagWork, into: ID.tagIdeas).map(\.name)) == ["Sam", "Priya"])
        #expect(index.affectedBy(merging: ID.tagPersonal, into: ID.tagIdeas).isEmpty)
    }

    /// The person rows' status: not invited without a share or a participant, invited while pending, accepted, and
    /// paused with sync off or a share changed outside Transcribe.
    @Test func personStatus() {
        let pending = OwnedShareParticipants(url: nil, others: 1, accepted: 0, changedOutside: false)
        let accepted = OwnedShareParticipants(url: nil, others: 1, accepted: 1, changedOutside: false)
        let nobody = OwnedShareParticipants(url: nil, others: 0, accepted: 0, changedOutside: false)
        #expect(SharePersonStatus.make(shareExists: false, participants: nil, changedOutside: false, syncOn: true) == .notInvited)
        #expect(SharePersonStatus.make(shareExists: false, participants: accepted, changedOutside: false, syncOn: true) == .notInvited)
        #expect(SharePersonStatus.make(shareExists: true, participants: nobody, changedOutside: false, syncOn: true) == .notInvited)
        #expect(SharePersonStatus.make(shareExists: true, participants: pending, changedOutside: false, syncOn: true) == .invited)
        #expect(SharePersonStatus.make(shareExists: true, participants: accepted, changedOutside: false, syncOn: true) == .accepted)
        #expect(SharePersonStatus.make(shareExists: true, participants: accepted, changedOutside: true, syncOn: true) == .paused)
        #expect(SharePersonStatus.make(shareExists: true, participants: accepted, changedOutside: false, syncOn: false) == .paused)
    }
}
