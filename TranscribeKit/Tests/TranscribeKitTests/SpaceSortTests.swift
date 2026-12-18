import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The space options of 2026-12-18 (`spaces.md` "Space switcher" and "Sort into spaces"): the switcher's No space, and
/// Sort Into Spaces' planner, store writes, Undo and model fallback.
@Suite("Space options and Sort Into Spaces")
@MainActor
struct SpaceSortTests {
    let work = UUID()
    let reno = UUID()
    let karan = UUID()
    let sam = UUID()
    let me = UUID()

    var spaces: [SpaceItem] { [SpaceItem(id: work, name: "Work", order: 0), SpaceItem(id: reno, name: "Renovation", order: 1)] }

    func speaker(_ p: UUID?, _ seconds: Double, _ label: SpeakerLabelState = .named) -> SpaceFiling.Speaker {
        SpaceFiling.Speaker(profileID: p, label: label, seconds: seconds)
    }

    func rec(_ space: UUID?, _ speakers: [SpaceFiling.Speaker], byHand: Bool = false,
             at offset: TimeInterval = 0) -> SpaceSort.Recording {
        SpaceSort.Recording(id: UUID(), title: "R", createdAt: Date(timeIntervalSince1970: 1_000_000 + offset),
                            spaceID: space, setByHand: byHand, speakers: speakers, meProfileID: me)
    }

    // MARK: The switcher's choice

    @Test func noSpaceIsOnlyValidWhileThereIsASpace() {
        #expect(Spaces.validSelection(SpaceSelection.noSpace, in: spaces) == .noSpace)
        #expect(Spaces.validSelection(SpaceSelection.noSpace, in: []) == .all)
        #expect(Spaces.validSelection(SpaceSelection.space(UUID()), in: spaces) == .all)
        #expect(Spaces.validSelection(SpaceSelection.space(work), in: spaces) == .space(work))
        #expect(HomeScreen.fallbackSelection(SpaceSelection.noSpace, spaces: []) == .all)
        #expect(HomeScreen.fallbackSelection(SpaceSelection.noSpace, spaces: spaces) == nil)
        #expect(HomeScreen.place(selection: .noSpace, spaces: spaces) == HomePlace(scope: .noSpace))
        #expect(HomeScreen.place(selection: .space(work), spaces: spaces) == HomePlace(scope: .space(work), spaceName: "Work"))
        #expect(SpaceSelection.noSpace.scope == .noSpace && SpaceSelection.noSpace.spaceID == nil)
    }

    @Test func noSpaceShowsWhileSomethingIsInNoSpaceOrItIsChosen() {
        #expect(Spaces.offersNoSpace(spaceCount: 2, hasRecordingInNoSpace: true, isSelected: false))
        #expect(!Spaces.offersNoSpace(spaceCount: 2, hasRecordingInNoSpace: false, isSelected: false))
        #expect(Spaces.offersNoSpace(spaceCount: 2, hasRecordingInNoSpace: false, isSelected: true))
        #expect(!Spaces.offersNoSpace(spaceCount: 0, hasRecordingInNoSpace: true, isSelected: true))
        let known: Set<UUID> = [work]
        #expect(Spaces.anyInNoSpace([work, nil], known: known))
        #expect(Spaces.anyInNoSpace([work, reno], known: known), "a space that is not here counts as none")
        #expect(!Spaces.anyInNoSpace([work, work], known: known))
    }

    @Test func theSettingKeepsNoSpaceUntilASpaceOrAllIsChosen() throws {
        let suite = "space-selection-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.spaceSelection == .all)
        settings.spaceSelection = .noSpace
        #expect(settings.spaceSelection == .noSpace && settings.selectedSpaceID == nil)
        #expect(AppSettings(defaults: defaults).spaceSelection == .noSpace, "kept across launches")
        settings.selectedSpaceID = work
        #expect(settings.spaceSelection == .space(work))
        settings.spaceSelection = .noSpace
        settings.selectedSpaceID = nil
        #expect(settings.spaceSelection == .all, "choosing All leaves No space")
    }

    @Test func theMacTimelineScopesNoSpace() {
        #expect(MacHomeModel.scope(selectedSpace: work, noSpace: true) == .noSpace)
        #expect(MacHomeModel.scope(selectedSpace: nil, noSpace: false) == .all)
        let empty = MacHomeModel.empty(rowCount: 0, query: SearchTabQuery(), selectedSpace: nil, noSpace: true,
                                       spaceName: nil, chips: [])
        #expect(empty == .timeline(TimelineModel.emptyState(scope: .noSpace, whose: .all, platform: .mac)))
    }

    // MARK: People

    @Test func aPersonGetsTheSpacesHoldingAThirdOfTheirTime() {
        let people = [SpaceSort.Person(id: karan, name: "Karan"), SpaceSort.Person(id: sam, name: "Sam"),
                      SpaceSort.Person(id: me, name: "Liam", isMe: true)]
        let recordings = [rec(work, [speaker(karan, 60), speaker(me, 100)]), rec(reno, [speaker(karan, 20)]),
                          rec(reno, [speaker(sam, 30)]), rec(work, [speaker(sam, 30)]),
                          rec(nil, [speaker(karan, 500)])]   // in no space: never counted
        let picks = SpaceSort.suggestPeople(people, recordings: recordings, spaces: spaces)
        #expect(picks == [SpaceSort.PersonPick(id: karan, name: "Karan", spaceIDs: [work]),
                          SpaceSort.PersonPick(id: sam, name: "Sam", spaceIDs: [work, reno])])
    }

    @Test func peopleAlreadyInASpaceUnrecognisedOrBarelyHeardGetNothing() {
        let people = [SpaceSort.Person(id: karan, name: "Karan", spaceIDs: [reno]), SpaceSort.Person(id: sam, name: "Sam")]
        let recordings = [rec(work, [speaker(karan, 100)]), rec(work, [speaker(sam, 100, .suggested)]),
                          rec(work, [speaker(sam, 20)])]
        #expect(SpaceSort.suggestPeople(people, recordings: recordings, spaces: spaces).isEmpty)
    }

    // MARK: Recordings

    @Test func candidatesAreFiledByTheirPeopleIncludingThoseJustSuggested() {
        let karanPick = SpaceSort.PersonPick(id: karan, name: "Karan", spaceIDs: [work])
        let byKaran = rec(nil, [speaker(karan, 40), speaker(sam, 10)], at: 2)
        let nobody = rec(nil, [speaker(nil, 40, .unnamed)], at: 1)
        let byHand = rec(nil, [speaker(karan, 40)], byHand: true)
        let filed = rec(reno, [speaker(karan, 40)])
        let plan = SpaceSort.planByPeople([nobody, byKaran, byHand, filed], spaces: spaces, people: [karanPick])
        #expect(plan.picks.map(\.id) == [byKaran.id])
        #expect(plan.picks.first?.spaceID == work && plan.picks.first?.source == .person(karan))
        #expect(plan.left.map(\.id) == [nobody.id])
    }

    @Test func theModelReadsTheSummaryElseTheStartOfTheTranscript() {
        let lines = (1...200).map { "Karan: line \($0) about the kitchen" }
        let text = SpaceSort.modelText(summary: nil, transcriptLines: lines) ?? ""
        #expect(!text.isEmpty && text.count <= SpaceSort.transcriptCharacters)
        #expect(text.hasPrefix("Karan: line 1 about") && text.hasSuffix("kitchen"), "cut at a line end")
        #expect(SpaceSort.modelText(summary: nil, transcriptLines: ["  ", ""]) == nil)
    }

    @Test func theReviewGroupsBySpaceInOrder() {
        let karanPick = SpaceSort.PersonPick(id: karan, name: "Karan", spaceIDs: [work])
        let a = SpaceSort.RecordingPick(id: UUID(), title: "A", createdAt: Date(timeIntervalSince1970: 1), spaceID: reno,
                                        source: .model)
        let b = SpaceSort.RecordingPick(id: UUID(), title: "B", createdAt: Date(timeIntervalSince1970: 2), spaceID: work,
                                        source: .person(karan))
        let groups = SpaceSort.groups(people: [karanPick], recordings: [a, b], spaces: spaces)
        #expect(groups.map(\.space.name) == ["Work", "Renovation"])
        #expect(SpaceSort.groupLine(groups[0]) == "1 recording · Karan")
        #expect(SpaceSortCopy.reason(.person(karan), personNames: [karan: "Karan"]) == "Karan spoke most")
        #expect(SpaceSortCopy.backlog(recordings: 12, people: 3) == "12 recordings and 3 people aren't in a space yet.")
        #expect(SpaceSortCopy.applied(recordings: 18, people: 1) == "Filed 18 recordings and 1 person.")
    }

    // MARK: The store and the job

    func space(_ h: WP3Harness, _ name: String, order: Int) throws -> UUID {
        let f = Folder(name: name, createdAt: Seeds.Dates.d)
        f.kind = .space
        f.spaceOrder = order
        h.context.insert(f)
        try h.context.save()
        return f.id
    }

    func person(_ h: WP3Harness, _ name: String, in spaces: [UUID] = []) throws -> VoiceProfile {
        let p = VoiceProfile(name: name, colourSlot: 0, embeddingModelKey: EmbeddingModelID.fake.key, now: Seeds.Dates.d)
        p.tagIDs = spaces
        h.context.insert(p)
        try h.context.save()
        return p
    }

    /// A ready recording (S1 30 s, S2 20 s), S1 named as `p` when given.
    func recording(_ h: WP3Harness, _ p: VoiceProfile? = nil) throws -> UUID {
        let id = try h.readyRecording(turns: SeedContent.conversationB,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 12, total: 30, vector: nil),
                                               WP3Docs.draft("S2", 2, clean: 8, total: 20, vector: nil)])
        if let p, let s = try h.recording(id).speakers.first(where: { $0.key == "S1" }) {
            s.profile = p
            s.label = .named
            try h.context.save()
        }
        return id
    }

    @Test func applyFilesPeopleAndRecordingsAndUndoPutsThemBack() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let karan = try person(h, "Karan")
        let filed = try recording(h, karan)
        try h.store.setSpace(work, for: filed, byHand: true)          // Karan's time is in Work
        let left = try recording(h, karan)                              // in no space, Karan spoke most
        let other = try recording(h)                                    // nobody: the model's
        let model = ScriptedTextGenerator(responder: { _ in .text("Work") })
        let job = SpaceSortJob(store: h.store) { [SpaceSortJob.Model(name: "Fake") { model }] }
        #expect(job.canStart && job.backlogRecordings == 2 && job.backlogPeople == 1)

        await job.start()
        #expect(job.phase == .review)
        #expect(job.people.map(\.id) == [karan.id])
        #expect(Set(job.recordings.map(\.id)) == [left, other])
        #expect(job.recordings.first { $0.id == left }?.source == .person(karan.id))
        #expect(job.recordings.first { $0.id == other }?.source == .model)
        #expect(job.modelsUsed == ["Fake"] && !job.noModel)
        #expect(await model.requests.count == 1, "only the recording no rule filed is sent")

        // Unticking Karan unticks the recording filed only because of him; ticking him again ticks it back.
        job.setIncluded(person: karan.id, false)
        #expect(!job.isIncluded(recording: left))
        job.setIncluded(person: karan.id, true)
        #expect(job.isIncluded(recording: left))

        let undo = try job.apply()
        #expect(try h.recording(left).spaceID == work)
        #expect(try h.recording(left).spaceSetByHand == false, "filed as filing files, not by hand")
        #expect(try h.recording(other).spaceID == work)
        #expect(karan.tagIDSet.contains(work))
        #expect(try h.recording(filed).spaceSetByHand == true)

        try h.store.undoSpaceSort(undo)
        #expect(try h.recording(left).spaceID == nil)
        #expect(try h.recording(other).spaceID == nil)
        #expect(!karan.tagIDSet.contains(work))
        #expect(try h.recording(filed).spaceID == work, "a recording the sort did not file is untouched")
    }

    @Test func aModelThatCannotRunPassesToTheNextInListOrder() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        _ = try space(h, "Work", order: 0)
        let reno = try space(h, "Renovation", order: 1)
        let id = try recording(h)
        let broken = ScriptedTextGenerator(responder: { _ in .fail(.unavailable(.modelNotReady)) })
        let second = ScriptedTextGenerator(responder: { _ in .text("Renovation") })
        let job = SpaceSortJob(store: h.store) {
            [SpaceSortJob.Model(name: "First") { broken }, SpaceSortJob.Model(name: "Second") { second }]
        }
        await job.start()
        #expect(job.recordings.map(\.id) == [id] && job.recordings.first?.spaceID == reno)
        #expect(job.modelsUsed == ["Second"])
    }

    @Test func withNoModelOnlyThePeopleRuleRunsAndNothingIsWritten() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        _ = try space(h, "Work", order: 0)
        let id = try recording(h)
        let job = SpaceSortJob(store: h.store) { [] }
        await job.start()
        #expect(job.recordings.isEmpty && job.noModel && job.staysCount == 1)
        #expect(try h.recording(id).spaceID == nil)
    }

    @Test func aTextTheModelRefusesStaysAndTheModelGoesOn() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        _ = try space(h, "Work", order: 0)
        _ = try recording(h)
        _ = try recording(h)
        let calls = Counter()
        let model = ScriptedTextGenerator(responder: { _ in calls.next() == 0 ? .fail(.refusal) : .text("Work") })
        let job = SpaceSortJob(store: h.store) { [SpaceSortJob.Model(name: "Only") { model }] }
        await job.start()
        #expect(job.recordings.count == 1 && job.staysCount == 1)
        #expect(job.modelsUsed == ["Only"])
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { defer { n += 1 }; return n } }
    }
}
