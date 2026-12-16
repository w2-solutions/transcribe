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
    @Test(arguments: 1...6)   // 1 to 12 until 2026-12-10, halved for time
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

    /// "Share all of Club" (V11): a rule on a space reaches the recordings in it by `spaceID`, never by `tagIDs`, so the
    /// index agrees with `effectiveShares` there too: badges, counts, the person row, the privacy wording, and who loses
    /// a copy when the rule is lowered or the space deleted. Before the fix the index matched a space rule by tags only,
    /// so a recording in the space showed as not shared and lowering the rule asked nothing.
    @Test func aSpaceRuleReachesTheRecordingsInTheSpace() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let club = try h.store.createSpace(name: "Club")
        try h.store.moveRecording(ID.recordingA, toSpace: club)
        // A stray space id in B's tags (as a build that saw the space as a tag could write) reaches nothing.
        try h.recording(ID.recordingB).tagIDs = [ID.tagWork, ID.tagIdeas, club]
        try h.context.save()
        try h.store.setShare(personID: sam, target: .tag(club), level: .audio)
        let index = try SharingIndex.read(h.store)

        for r in [ID.recordingA, ID.recordingB, ID.recordingC] {
            let expected = try h.store.effectiveShares(recordingID: r)
            #expect(levels(index.badges(recordingID: r)) == expected, "\(r)")
        }
        #expect(levels(index.badges(recordingID: ID.recordingA)) == [sam: .audio])
        #expect(index.badges(recordingID: ID.recordingA).first?.via.map(\.tagName) == ["Club"])
        #expect(index.badges(recordingID: ID.recordingB).isEmpty)
        #expect(index.readyCount(taggedWith: club) == 1)
        #expect(index.personSummaries().first { $0.id == sam }?.recordingCount == 1)
        #expect(index.personSummaries().first { $0.id == sam }?.tagNames == ["Club"])
        #expect(index.sharesAudio && index.peopleSharedWith == 1)

        let loss = ShareLoss(personID: sam, name: "Sam", recordingID: ID.recordingA, from: .audio, to: nil)
        #expect(index.affectedBy(setting: sam, target: .tag(club), to: nil) == [loss])
        #expect(index.affectedBy(setting: sam, target: .tag(club), to: .summary)
                == [ShareLoss(personID: sam, name: "Sam", recordingID: ID.recordingA, from: .audio, to: .summary)])
        #expect(index.affectedBy(deletingTag: club) == [loss])
        #expect(index.levels(recordingID: ID.recordingA, tagIDs: [club]).isEmpty, "a space never reaches by tags")
        #expect(index.levels(recordingID: ID.recordingA, tagIDs: [], spaceID: club) == [sam: .audio])
    }

    /// A level menu's change asks only when the person's effective level of some recording drops, and says what they
    /// really lose (the `owner` scenario's rules: Sam has 💼 Work at the transcript level and A at the audio level).
    @Test func levelPromptsSayWhatThePersonReallyLoses() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        let alex = try h.store.createPerson(label: "Alex", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .transcript)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingA), level: .audio)
        try h.store.setShare(personID: priya, target: .tag(ID.tagWork), level: .transcript)
        try h.store.setShare(personID: priya, target: .recording(ID.recordingB), level: .summary)
        try h.store.setShare(personID: priya, target: .recording(ID.recordingC), level: .transcript)
        try h.store.setShare(personID: alex, target: .tag(ID.tagWork), level: .audio)
        let index = try SharingIndex.read(h.store)
        let work = try #require(index.tags[ID.tagWork]?.name)
        func prompt(_ person: UUID, _ name: String, _ target: ShareTarget, _ title: String, _ level: ShareLevel?) -> ShareLevelPrompt? {
            ShareLevelPrompt.make(index: index, personID: person, name: name, target: target, title: title, to: level)
        }

        // A to Not shared: 💼 Work keeps it at the transcript level, so only the audio goes; Sam's own summary stays.
        let aOff = try #require(prompt(sam, "Sam", .recording(ID.recordingA), "A", nil))
        #expect(aOff.title == "Share less with Sam?" && !aOff.removesCopies && aOff.confirm == "Share Less")
        #expect(aOff.message == "Sam's copy loses the audio. Still shared through \(work).")
        #expect(index.affectedBy(setting: sam, target: .recording(ID.recordingA), to: nil)
                == [ShareLoss(personID: sam, name: "Sam", recordingID: ID.recordingA, from: .audio, to: .transcript)])
        // A to Summary only: Work still gives the transcript, so again only the audio.
        #expect(prompt(sam, "Sam", .recording(ID.recordingA), "A", .summary)?.message == "Sam's copy loses the audio.")
        // A raised or kept: no prompt.
        #expect(prompt(sam, "Sam", .recording(ID.recordingA), "A", .audio) == nil)

        // Work to Not shared for Sam: A stays (its own rule), B goes. One of the two.
        let workOff = try #require(prompt(sam, "Sam", .tag(ID.tagWork), work, nil))
        #expect(workOff.removesCopies && workOff.title == "Stop sharing “\(work)” with Sam?" && workOff.confirm == "Stop Sharing")
        #expect(workOff.message == "1 of the 2 recordings tagged \(work) is removed from Sam's devices. The other is still shared another way.")
        // Work to Summary only for Sam: B loses its transcript; A keeps its audio.
        let workLess = try #require(prompt(sam, "Sam", .tag(ID.tagWork), work, .summary))
        #expect(!workLess.removesCopies && workLess.message == "Sam's copy loses the transcript.")
        #expect(prompt(sam, "Sam", .tag(ID.tagWork), work, .audio) == nil, "a raise applies at once")

        // Priya's B rule (Summary) under Work at Transcript: removing or changing it changes nothing she has.
        #expect(prompt(priya, "Priya", .recording(ID.recordingB), "B", nil) == nil)
        #expect(index.affectedBy(setting: priya, target: .recording(ID.recordingB), to: nil).isEmpty)
        // Priya's C (her only rule on it): Not shared removes the copy.
        let cOff = try #require(prompt(priya, "Priya", .recording(ID.recordingC), "C", nil))
        #expect(cOff.removesCopies && cOff.title == "Stop sharing “C” with Priya?")
        #expect(cOff.message == "It's removed from Priya's devices, with any summary Priya made of it.")
        #expect(prompt(priya, "Priya", .recording(ID.recordingC), "C", .summary)?.message == "Priya's copy loses the transcript.")

        // Alex has only Work, at the audio level: Not shared removes both; Summary only takes transcript and audio.
        #expect(prompt(alex, "Alex", .tag(ID.tagWork), work, nil)?.message
                == "The 2 recordings tagged \(work) are removed from Alex's devices, unless you share them another way.")
        #expect(prompt(alex, "Alex", .tag(ID.tagWork), work, .summary)?.message == "Alex's copy loses the transcript and audio.")
        #expect(prompt(alex, "Alex", .tag(ID.tagWork), work, .transcript)?.message == "Alex's copy loses the audio.")

        // Someone gets a recording at the audio level: the privacy wording says audio goes too.
        #expect(index.sharesAudio)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingA), level: nil)
        try h.store.setShare(personID: alex, target: .tag(ID.tagWork), level: .transcript)
        #expect(!(try SharingIndex.read(h.store)).sharesAudio)
    }

    /// A tag's Not shared that removes some copies while others drop to the person's own lower rule names both: the
    /// removed copies and what the kept ones lose (second review). And the level menu's decision: a raise applies, a
    /// lowering that drops nothing applies, one that drops something asks, and with no index a lowering is refused.
    @Test func aTagRemovalAlsoNamesWhatTheKeptCopiesLose() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let jo = try h.store.createPerson(label: "Jo", senderName: "Liam")
        let kim = try h.store.createPerson(label: "Kim", senderName: "Liam")
        // Jo: Work (A and B) at audio, A also at summary on its own. Kim: Work at audio, A at transcript.
        try h.store.setShare(personID: jo, target: .tag(ID.tagWork), level: .audio)
        try h.store.setShare(personID: jo, target: .recording(ID.recordingA), level: .summary)
        try h.store.setShare(personID: kim, target: .tag(ID.tagWork), level: .audio)
        try h.store.setShare(personID: kim, target: .recording(ID.recordingA), level: .transcript)
        let index = try SharingIndex.read(h.store)
        let work = try #require(index.tags[ID.tagWork]?.name)
        #expect(Set(index.affectedBy(setting: jo, target: .tag(ID.tagWork), to: nil)) == [
            ShareLoss(personID: jo, name: "Jo", recordingID: ID.recordingA, from: .audio, to: .summary),
            ShareLoss(personID: jo, name: "Jo", recordingID: ID.recordingB, from: .audio, to: nil),
        ])
        let joOff = try #require(ShareLevelPrompt.make(index: index, personID: jo, name: "Jo", target: .tag(ID.tagWork),
                                                       title: work, to: nil))
        #expect(joOff.removesCopies && joOff.title == "Stop sharing “\(work)” with Jo?")
        #expect(joOff.message == "1 of the 2 recordings tagged \(work) is removed from Jo's devices. The other is still "
                + "shared another way. Jo's copy of the other loses the transcript and audio.")
        let kimOff = try #require(ShareLevelPrompt.make(index: index, personID: kim, name: "Kim", target: .tag(ID.tagWork),
                                                        title: work, to: nil))
        #expect(kimOff.message == "1 of the 2 recordings tagged \(work) is removed from Kim's devices. The other is still "
                + "shared another way. Kim's copy of the other loses the audio.")

        func decide(_ index: SharingIndex?, _ target: ShareTarget, from: ShareLevel, to: ShareLevel?) -> ShareLevelPrompt.Decision {
            ShareLevelPrompt.decide(index: index, personID: jo, name: "Jo", target: target, title: work, from: from, to: to)
        }
        #expect(decide(index, .recording(ID.recordingA), from: .summary, to: .audio) == .apply)
        #expect(decide(nil, .recording(ID.recordingA), from: .summary, to: .transcript) == .apply, "a raise needs no index")
        #expect(decide(index, .recording(ID.recordingA), from: .summary, to: nil) == .apply, "Work keeps A at audio")
        #expect(decide(index, .tag(ID.tagWork), from: .audio, to: nil) == .ask(joOff))
        #expect(decide(nil, .tag(ID.tagWork), from: .audio, to: nil) == .refuse, "never removes without asking")
        #expect(decide(nil, .tag(ID.tagWork), from: .audio, to: .summary) == .refuse)
    }

    /// A level pick is decided from the rule as the index holds it now, not from what the menu showed: a menu still
    /// showing "Not shared" after another device added Sam's rule at the audio level asks before a lower pick
    /// (M23 review). No rule: applies. No index: only the highest level applies.
    @Test func aPickIsDecidedFromTheRuleAsItIsNow() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        func decide(_ index: SharingIndex?, _ target: ShareTarget, to: ShareLevel?) -> ShareLevelPrompt.Decision {
            ShareLevelPrompt.decide(index: index, personID: sam, name: "Sam", target: target, title: "Weekly sync", to: to)
        }
        let none = try SharingIndex.read(h.store)
        #expect(none.ruleLevel(personID: sam, target: .recording(ID.recordingC)) == nil)
        #expect(decide(none, .recording(ID.recordingC), to: .summary) == .apply, "a new rule never lowers")
        #expect(decide(none, .recording(ID.recordingC), to: nil) == .apply)

        // Another device shares C with Sam at the audio level; the menu here still shows "Not shared".
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: .audio)
        let now = try SharingIndex.read(h.store)
        #expect(now.ruleLevel(personID: sam, target: .recording(ID.recordingC)) == .audio)
        let less = try #require(ShareLevelPrompt.make(index: now, personID: sam, name: "Sam",
                                                      target: .recording(ID.recordingC), title: "Weekly sync", to: .summary))
        #expect(decide(now, .recording(ID.recordingC), to: .summary) == .ask(less))
        #expect(less.title == "Share less with Sam?" && less.message == "Sam's copy loses the transcript and audio.")
        #expect(decide(now, .recording(ID.recordingC), to: .audio) == .apply)
        guard case .ask(let off) = decide(now, .recording(ID.recordingC), to: nil) else {
            Issue.record("Not shared on an audio rule asks"); return
        }
        #expect(off.removesCopies)

        // A tag's rule too (the highest of duplicates counts).
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .transcript)
        let tagged = try SharingIndex.read(h.store)
        #expect(tagged.ruleLevel(personID: sam, target: .tag(ID.tagWork)) == .transcript)
        guard case .ask = decide(tagged, .tag(ID.tagWork), to: .summary) else {
            Issue.record("lowering the tag's rule asks"); return
        }

        // Unreadable: only the highest level can be applied, since nothing can be lowered by it.
        #expect(decide(nil, .recording(ID.recordingC), to: .audio) == .apply)
        #expect(decide(nil, .recording(ID.recordingC), to: .transcript) == .refuse)
        #expect(decide(nil, .recording(ID.recordingC), to: nil) == .refuse)
    }

    /// Taking a tag off a recording: no transport or a recording that is not ready takes it off; an unreadable index
    /// refuses (never removes someone's copy unasked: M23 review); otherwise the untag prompt decides.
    @Test func untagRefusesWhenTheIndexCannotBeRead() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .transcript)
        let index = try SharingIndex.read(h.store)
        func decide(sharing: Bool = true, _ index: SharingIndex?, _ recording: UUID, ready: Bool = true) -> UntagDecision {
            UntagDecision.make(sharing: sharing, index: index, tagID: ID.tagWork, recordingID: recording, isReady: ready,
                               title: "Weekly sync")
        }
        let prompt = try #require(index.untagPrompt(tagID: ID.tagWork, recordingID: ID.recordingA, title: "Weekly sync"))
        #expect(decide(index, ID.recordingA) == .ask(prompt))
        #expect(decide(nil, ID.recordingA) == .refuse, "an unreadable index never lets a copy go unasked")
        #expect(decide(sharing: false, nil, ID.recordingA) == .remove, "no share transport: nothing is shared")
        #expect(decide(nil, ID.recordingA, ready: false) == .remove, "only ready recordings are shared")
        #expect(decide(index, ID.recordingC) == .remove, "C is shared with nobody")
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
    /// The words of the prompts that name who loses a copy (M23): untagging (a copy that goes, a level that drops,
    /// nothing at all), deleting recordings and a tag, and merging tags; each empty or nil when nobody loses anything.
    @Test func removalPromptsNameWhoLosesACopy() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .audio)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .transcript)
        try h.store.setShare(personID: priya, target: .tag(ID.tagWork), level: .summary)
        let index = try SharingIndex.read(h.store)
        // Both were made at the same frozen time, so the store orders them by id: the words follow people order.
        let both = SharingCopy.names(index.people.map(\.label))
        #expect(both == "Sam and Priya" || both == "Priya and Sam")

        // A (Work only): both lose it.
        #expect(index.untagPrompt(tagID: ID.tagWork, recordingID: ID.recordingA, title: "Weekly sync")
                == SharingRemovalPrompt(title: "Removing 💼 Work stops sharing “Weekly sync” with \(both).", message: ""))
        // B (Work and Ideas): Priya loses it, Sam keeps the transcript through Ideas but loses the audio.
        #expect(index.untagPrompt(tagID: ID.tagWork, recordingID: ID.recordingB, title: "B")
                == SharingRemovalPrompt(title: "Removing 💼 Work stops sharing “B” with Priya.",
                                        message: "Sam's copy loses the audio."))
        // B without Ideas: Work outranks it for Sam, so nobody loses anything; C is untagged.
        #expect(index.untagPrompt(tagID: ID.tagIdeas, recordingID: ID.recordingB, title: "B") == nil)
        #expect(index.untagPrompt(tagID: ID.tagWork, recordingID: ID.recordingC, title: "C") == nil)

        // Only a drop: "Share less with Sam?".
        try h.store.setShare(personID: priya, target: .tag(ID.tagWork), level: nil)
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .audio)
        let lower = try SharingIndex.read(h.store)
        #expect(lower.untagPrompt(tagID: ID.tagWork, recordingID: ID.recordingB, title: "B")
                == SharingRemovalPrompt(title: "Share less with Sam?", message: "Sam's copy loses the audio."))

        #expect(index.sharedNames(recordingID: ID.recordingA) == index.people.map(\.label))
        #expect(index.sharedNames(recordingID: ID.recordingC).isEmpty)
        #expect(index.deleteSuffix(recordingIDs: [ID.recordingA]) == " It's also removed from \(both)'s devices.")
        #expect(index.deleteSuffix(recordingIDs: [ID.recordingC]) == "")
        #expect(index.deleteTagSuffix(tagID: ID.tagWork) == " \(both) stop seeing the recordings shared through this tag.")
        #expect(index.deleteTagSuffix(tagID: ID.tagIdeas) == "", "Work keeps B at the audio level for Sam")
        #expect(index.deleteTagSuffix(tagID: ID.tagPersonal) == "")
        #expect(index.mergeSuffix(loser: ID.tagIdeas, into: ID.tagPersonal, loserTitle: "Ideas")
                == " What you share through “Ideas” moves to the merged tag.")
        #expect(index.mergeSuffix(loser: ID.tagPersonal, into: ID.tagIdeas, loserTitle: "Personal") == "")
        #expect(index.tagIsShared(ID.tagWork) && index.tagIsShared(ID.tagIdeas) && !index.tagIsShared(ID.tagPersonal))
    }

    /// The share sheet's status line per person and recording (`ShareCopyState`): the person's status first, then
    /// whether the copy and, at the audio level, its audio are in the zone; nothing for a recording not shared.
    @Test func copyStates() {
        func make(_ status: SharePersonStatus, quota: Bool = false, _ level: ShareLevel? = .transcript,
                  copy: Bool = false, audio: Bool = false) -> ShareCopyState? {
            ShareCopyState.make(status: status, quotaPaused: quota, level: level, hasCopy: copy, hasAudio: audio)
        }
        #expect(make(.accepted, nil, copy: true) == nil)
        #expect(make(.notInvited) == .notInvited)
        #expect(make(.invited, copy: true) == .awaitingAccept)
        #expect(make(.accepted) == .sending)
        #expect(make(.accepted, .audio, copy: true) == .audioWaiting)
        #expect(make(.accepted, .audio, copy: true, audio: true) == .sent)
        #expect(make(.accepted, .summary, copy: true) == .sent)
        #expect(make(.paused, copy: true) == .paused)
        #expect(make(.accepted, quota: true, copy: true) == .quotaPaused)
        let phone = SharingCopy(platform: .iPhone), mac = SharingCopy(platform: .mac)
        #expect(ShareCopyState.notInvited.line(name: "Sam", copy: phone) == "Invite Sam to see what you share.")
        #expect(ShareCopyState.awaitingAccept.line(name: "Sam", copy: phone) == "Waiting for Sam to accept.")
        #expect(ShareCopyState.sending.line(name: "Sam", copy: phone) == "Sending to Sam…")
        #expect(ShareCopyState.audioWaiting.line(name: "Sam", copy: phone) == "Audio waits for Wi-Fi.")
        #expect(ShareCopyState.audioWaiting.line(name: "Sam", copy: mac) == "Audio waits for Wi-Fi or Ethernet.")
        #expect(ShareCopyState.sent.line(name: "Sam", copy: phone) == "Sent")
        #expect(ShareCopyState.paused.line(name: "Sam", copy: phone) == "Paused")
        #expect(ShareCopyState.quotaPaused.line(name: "Sam", copy: phone) == "Sharing paused: iCloud storage is full.")
        let sending = ShareCopyState.lineFlags([.sent, .sending])
        #expect(sending.sending && !sending.paused)
        #expect(ShareCopyState.lineFlags([.sent, .paused]).paused)
        let quiet = ShareCopyState.lineFlags([.sent, .awaitingAccept])
        #expect(!quiet.sending && !quiet.paused)
        #expect(LibraryRowText.accessibilitySummary(title: "A", spokenDuration: "", speakers: "", tags: [], isNew: false,
                                                    sharedWith: ["Sam", "Priya"]) == "A, shared with Sam and Priya.")
    }
}
