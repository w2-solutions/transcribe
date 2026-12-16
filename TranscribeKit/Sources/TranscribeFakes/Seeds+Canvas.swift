import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

// The `canvas` seed (redesign, `home-timeline.md` "Seed"): the library the redesign boards draw
// (`/mnt/project-files/redesign/canvas/*.dc.html`), so a fake-engine run can be screenshotted beside them. Liam is
// "You"; the saved voices are Karan, Priya, Mei and Sam; four spaces (Work, Personal, Footy club, Renovation, in that
// order) and four tags (Clients, Health, Home, Ideas); five recordings: today's "Physio appointment" with its question
// "Is this Priya?", yesterday's "Site handover with Karan" (the transcript boards' turns and summary), "Weekly sync" and
// "Kitchen tiles with Sam", and a Footy club committee on Thursday with an unnamed "Speaker 3". Dana is a person this
// account shares with and has nothing shared; Sam (linked to his voice) gets Work and the site handover.
//
// Dates are relative to the day of the run's clock, so the boards' "Today" and "Yesterday" hold. To match the boards'
// "Thu 10 Dec" too, run with `TRANSCRIBE_NOW` on Wed 16 Dec 2026 in the afternoon (after 3 pm, so today's physio
// appointment has ended), e.g. `2026-12-16T15:30:00+11:00` on a device set to Sydney.
//
// Sam's shared copy "Quote for the deck" (today 11:05 am) lives in `Sharing.store`, which no seed writes: it comes
// from the fake sharing scenario `FakeCloud.canvasSharing(clock:)` (UI-test runs, `TRANSCRIBE_SHARING=canvas`), which
// also has Sam accepted.

public extension Seeds.ID {
    // Voices (Liam and Karan reuse `Seeds.ID.liam` and `Seeds.ID.karan`).
    static let canvasPriya = UUID(uuidString: "B0000000-0000-4000-8000-0000000000C1")!
    static let canvasMei = UUID(uuidString: "B0000000-0000-4000-8000-0000000000C2")!
    static let canvasSam = UUID(uuidString: "B0000000-0000-4000-8000-0000000000C3")!

    /// The spaces, in switcher order (`spaceOrder` 0…3).
    static let spaceWork = UUID(uuidString: "F0000000-0000-4000-8000-00000000A001")!
    static let spacePersonal = UUID(uuidString: "F0000000-0000-4000-8000-00000000A002")!
    static let spaceFootyClub = UUID(uuidString: "F0000000-0000-4000-8000-00000000A003")!
    static let spaceRenovation = UUID(uuidString: "F0000000-0000-4000-8000-00000000A004")!
    static var canvasSpaces: [UUID] { [spaceWork, spacePersonal, spaceFootyClub, spaceRenovation] }

    /// The tags (plain names; each draws its default emoji).
    static let tagClients = UUID(uuidString: "F0000000-0000-4000-8000-00000000B001")!
    static let tagHealth = UUID(uuidString: "F0000000-0000-4000-8000-00000000B002")!
    static let tagHome = UUID(uuidString: "F0000000-0000-4000-8000-00000000B003")!
    static let canvasTagIdeas = UUID(uuidString: "F0000000-0000-4000-8000-00000000B004")!

    /// Today 2:24 pm, 27 min, Personal (set by hand), tagged Health: Liam and an unnamed speaker suggested as Priya.
    static let canvasPhysio = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C1")!
    /// Yesterday 4:10 pm, 42:10, Work (filed), tagged Clients: Karan (S1) and Liam (S2); shared with Sam.
    static let canvasSiteHandover = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C2")!
    /// Yesterday 11:30 am, 1 h 4 min, Work (filed): Liam, Karan, Priya and an unnamed Speaker 4.
    static let canvasWeeklySync = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C3")!
    /// Yesterday 9:05 am, 9 min, Renovation (filed), tagged Home: Liam and Sam.
    static let canvasKitchenTiles = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C4")!
    /// Six days before today (Thu 10 Dec on the boards' Wed 16 Dec) 7:30 pm, 18 min, Footy club (set by hand): Liam, Mei
    /// and an unnamed "Speaker 3".
    static let canvasCommittee = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C5")!

    /// "MacBook Pro": the Mac whose new recordings Work files (`SpaceRules.filingDeviceIDs`), and which made the
    /// summaries with qwen3:14b. Never this device's own id.
    static let canvasMacBookPro = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C1")!

    /// The people this account shares with: Sam (accepted in `canvasSharing`; linked to his voice) and Dana (nothing
    /// shared, no voice).
    static let canvasSamPerson = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C2")!
    static let canvasDanaPerson = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C3")!
    /// Sam's rules: all of Work at the transcript level, and the site handover at the summary level.
    static let canvasSamRuleWork = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C4")!
    static let canvasSamRuleHandover = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C5")!
    /// `canvasSharing`: the person Sam made for this account in his own library (it names Sam's zone).
    static let canvasSamsRecipientPerson = UUID(uuidString: "E0000000-0000-4000-8000-0000000000C6")!
    /// `canvasSharing`: Sam's recording "Quote for the deck", shared with this account at the transcript level.
    static let canvasQuoteForTheDeck = UUID(uuidString: "A0000000-0000-4000-8000-0000000000C6")!
}

public extension Seeds {
    /// The `canvas` seed's words the UI tests and screenshot checks read.
    enum Canvas {
        public static let physioTitle = "Physio appointment"
        public static let siteHandoverTitle = "Site handover with Karan"
        public static let weeklySyncTitle = "Weekly sync"
        public static let kitchenTilesTitle = "Kitchen tiles with Sam"
        public static let committeeTitle = "Footy club committee"
        public static let quoteTitle = "Quote for the deck"
        /// The spaces in switcher order, and the tags in display order.
        public static let spaceNames = ["Work", "Personal", "Footy club", "Renovation"]
        public static let tagNames = ["Clients", "Health", "Home", "Ideas"]
        /// Durations as the boards print them (27 min, 42:10, 1 h 4 min, 9 min, 18 min; Sam's copy 18 min).
        public static let physioDuration: TimeInterval = 1622
        public static let siteHandoverDuration: TimeInterval = 2530
        public static let weeklySyncDuration: TimeInterval = 3852
        public static let kitchenTilesDuration: TimeInterval = 548
        public static let committeeDuration: TimeInterval = 1086
        public static let quoteDuration: TimeInterval = 1092
        /// The model and device the seeded summaries name.
        public static let summaryModel = "qwen3:14b"
        public static let macBookProName = "MacBook Pro"

        /// `hour:minute` on the day `day` days from the day of `now` (device calendar): `at(0, 14, 24)` is today 2:24 pm.
        public static func at(_ day: Int, _ hour: Int, _ minute: Int, now: Date) -> Date {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: now)
            return calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: today)!
        }
    }
}

// MARK: - Builder

extension SeedBuilder {
    /// The whole `canvas` library. Plain `@Model` inserts, as every seed; `linkSamplesToSpeakers` and the save are
    /// `Seeds.apply`'s.
    mutating func canvas(now: Date) throws {
        try clearSharingRows()
        let at = { (day: Int, hour: Int, minute: Int) in Seeds.Canvas.at(day, hour, minute, now: now) }

        // Spaces (kind space, in order; Work files the MacBook Pro's new recordings) and tags.
        let mbp = canvasMacBookPro(activeAt: now.addingTimeInterval(-2 * 60))
        let workRules = Data(#"{"claudeCanRead":true,"filingDeviceIDs":["\#(mbp.id.uuidString)"]}"#.utf8)
        var spaces: [UUID: Folder] = [:]
        for (order, (id, name)) in zip(Seeds.ID.canvasSpaces, Seeds.Canvas.spaceNames).enumerated() {
            let space = addTag(id: id, name: name, createdAt: Seeds.Dates.date(17, 8, 10 + order))
            space.kindRaw = TagKind.space.rawValue
            space.spaceOrder = order
            if id == Seeds.ID.spaceWork { space.spaceRulesData = workRules }
            spaces[id] = space
        }
        let tagIDs = [Seeds.ID.tagClients, Seeds.ID.tagHealth, Seeds.ID.tagHome, Seeds.ID.canvasTagIdeas]
        var tags: [UUID: Tag] = [:]
        for (k, (id, name)) in zip(tagIDs, Seeds.Canvas.tagNames).enumerated() {
            tags[id] = addTag(id: id, name: name, createdAt: Seeds.Dates.date(17, 8, 20 + k))
        }

        // Voices. Colours as the boards draw them: Karan cyan (0), Sam orange (1), Priya purple (2), Liam green (3),
        // Mei red (5).
        let liam = canvasProfile(id: Seeds.ID.liam, name: "Liam", slot: 3, named: Seeds.Dates.liamNamed)
        liam.isMe = true
        self.liam = liam
        let karan = canvasProfile(id: Seeds.ID.karan, name: "Karan", slot: 0, named: Seeds.Dates.karanNamed)
        self.karan = karan
        let priya = canvasProfile(id: Seeds.ID.canvasPriya, name: "Priya", slot: 2, named: Seeds.Dates.date(20, 9, 0))
        // "Needs a new sample on this iPhone" (or Mac), as the People boards show her.
        priya.needsResample = true
        let mei = canvasProfile(id: Seeds.ID.canvasMei, name: "Mei", slot: 5, named: Seeds.Dates.date(25, 19, 0))
        let sam = canvasProfile(id: Seeds.ID.canvasSam, name: "Sam", slot: 1, named: Seeds.Dates.date(30, 10, 0))
        // People in a space (V11 `VoiceProfile.tagIDs`): Karan, Priya and Mei are Work people (Spaces-How), Sam a
        // Renovation person. Liam ("You") is in none: filing never counts the user.
        for p in [karan, priya, mei] { p.tagIDs = [Seeds.ID.spaceWork] }
        sam.tagIDs = [Seeds.ID.spaceRenovation]

        // Recordings, newest first.
        try canvasPhysio(createdAt: at(0, 14, 24), space: spaces[Seeds.ID.spacePersonal], tag: tags[Seeds.ID.tagHealth],
                         liam: liam, mbp: mbp)
        try canvasSiteHandover(createdAt: at(-1, 16, 10), space: spaces[Seeds.ID.spaceWork],
                               tag: tags[Seeds.ID.tagClients], liam: liam, karan: karan, mbp: mbp)
        try canvasWeeklySync(createdAt: at(-1, 11, 30), space: spaces[Seeds.ID.spaceWork], liam: liam, karan: karan,
                             priya: priya, mbp: mbp)
        try canvasKitchenTiles(createdAt: at(-1, 9, 5), space: spaces[Seeds.ID.spaceRenovation],
                               tag: tags[Seeds.ID.tagHome], liam: liam, sam: sam, mbp: mbp)
        try canvasCommittee(createdAt: at(-6, 19, 30), space: spaces[Seeds.ID.spaceFootyClub], liam: liam, mei: mei,
                            mbp: mbp)

        canvasSharingRows(sam: sam)
    }

    /// Removes the sharing rows an earlier canvas run left (`Seeds.wipe` keeps people, rules and received summaries).
    func clearSharingRows() throws {
        for rule in try context.fetch(FetchDescriptor<ShareRule>()) { context.delete(rule) }
        for person in try context.fetch(FetchDescriptor<SharePerson>()) { context.delete(person) }
        for summary in try context.fetch(FetchDescriptor<ReceivedSummary>()) { context.delete(summary) }
    }

    func canvasProfile(id: UUID, name: String, slot: Int, named: Date) -> VoiceProfile {
        let p = VoiceProfile(id: id, name: name, colourSlot: slot, embeddingModelKey: Self.modelKey, now: named)
        context.insert(p)
        return p
    }

    /// "MacBook Pro": a Mac with qwen3:14b and Apple's model ready, last active at `activeAt`.
    func canvasMacBookPro(activeAt: Date) -> LibraryDevice {
        let secs = Int64(activeAt.timeIntervalSince1970.rounded(.down))
        let row = LibraryDevice(id: Seeds.ID.canvasMacBookPro, kind: CaptureChannel.mac, appVersion: "0.9.0",
                                summarizerRaw: SummarizerState.ready.rawValue, now: Seeds.Dates.date(17, 8, 0))
        row.summaryModel = Seeds.Canvas.summaryModel
        row.activeAt = activeAt
        row.modelsData = ModelRowCodec.encode(DeviceReport(auto: true, name: Seeds.Canvas.macBookProName, rows: [
            .init(k: ModelKey.local(.ollama, Seeds.Canvas.summaryModel).raw, s: RowStatus.ready.rawValue,
                  f: secs - 10 * 86_400, rs: secs - 3600, p: "localServer", m: Seeds.Canvas.summaryModel),
            .init(k: ModelKey.apple.raw, s: RowStatus.ready.rawValue, f: secs - 30 * 86_400, rs: secs - 86_400,
                  p: "apple", m: "apple.coreAdvanced3"),
        ]))
        context.insert(row)
        return row
    }

    /// Puts `r` in `space` (V11 `spaceID`, never in `tagIDs`) and gives it `tag`, as the store writes them.
    func file(_ r: Recording, in space: Folder?, byHand: Bool, tag: Tag?) {
        r.spaceID = space?.id
        if byHand { r.spaceSetByHand = true }
        if let tag { self.tag(r, [tag], primary: tag) }
    }

    /// A ready summary made on the MacBook Pro by qwen3:14b a minute after the recording ended; its title is the
    /// recording's automatic title.
    func canvasSummary(_ r: Recording, mbp: LibraryDevice, title: String, overview: String, keyPoints: [String] = [],
                       decisions: [String] = [], actionItems: [RecordingSummary.ActionItem] = []) throws {
        let by = RecordingSummary.Provenance(device: mbp.id, channel: CaptureChannel.mac, provider: "localServer",
                                             model: Seeds.Canvas.summaryModel, inputs: SummaryInputs.make(r).hash,
                                             promptVersion: 1, madeAt: r.createdAt.addingTimeInterval(r.duration + 60),
                                             how: .auto)
        try setSummary(r, .ready(title: title, overview: overview, keyPoints: keyPoints, decisions: decisions,
                                 actionItems: actionItems, method: .structured, by: by))
    }

    /// A speaker whose seconds come from its turns (clean speech 90 % of it).
    @discardableResult
    func canvasSpeaker(_ r: Recording, _ turns: [ScriptTurn], key: SpeakerKey, ordinal: Int, slot: Int,
                       vector: VoiceVector, label: SpeakerLabelState, profile: VoiceProfile? = nil) -> RecordingSpeaker {
        let total = turns.filter { $0.key == key }.reduce(0) { $0 + $1.segment.duration }
        return addSpeaker(r, key: key, ordinal: ordinal, slot: slot, clean: (total * 0.9).rounded(),
                          total: total.rounded(), vector: vector, label: label, profile: profile)
    }

    // MARK: Recordings

    /// Today 2:24 pm (`hasUnseenResult`): Liam (S1) and the physio (S2, 14 turns), unnamed and suggested as Priya
    /// ("Is this Priya?" on the home row, "Priya?" in People, "Speaker 2" on the Name sheet).
    mutating func canvasPhysio(createdAt: Date, space: Folder?, tag: Tag?, liam: VoiceProfile,
                               mbp: LibraryDevice) throws {
        let duration = Seeds.Canvas.physioDuration
        let turns = CanvasContent.timed(CanvasContent.physio, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasPhysio, createdAt: createdAt, turns: turns, duration: duration,
                                  stage: .ready, speakers: true, persons: ["S1": .liam, "S2": .stranger])
        r.hasUnseenResult = true
        file(r, in: space, byHand: true, tag: tag)
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 3,
                      vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 30), label: .autoLabelled,
                      profile: liam)
        let physio = canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 2,
                                   vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (62, 0.45), variant: 49),
                                   label: .suggested)
        physio.suggestedProfileID = Seeds.ID.canvasPriya
        physio.matchScore = 0.47
        try canvasSummary(r, mbp: mbp, title: Seeds.Canvas.physioTitle,
                          overview: "The knee is tracking well. Add the single-leg work twice a week and book a review in a month.",
                          keyPoints: ["The knee bends fully and the stairs no longer hurt.",
                                      "A wobble on single-leg squats is what the next month works on."],
                          actionItems: [RecordingSummary.ActionItem(text: "Do the single-leg work twice a week", owner: "Liam"),
                                        RecordingSummary.ActionItem(text: "Book a review in a month", owner: "Liam")])
    }

    /// Yesterday 4:10 pm: the transcript boards (T-iPhone-Transcript, T-Mac-Transcript): Karan (S1) at 0:04, 0:19 and
    /// 0:38, Liam (S2) at 0:11 and 0:31, then the handover talk to 42:10; the summary with its key points, decision
    /// and action items.
    mutating func canvasSiteHandover(createdAt: Date, space: Folder?, tag: Tag?, liam: VoiceProfile,
                                     karan: VoiceProfile, mbp: LibraryDevice) throws {
        let duration = Seeds.Canvas.siteHandoverDuration
        let turns = CanvasContent.conversation(CanvasContent.handoverOpening, pool: CanvasContent.handoverPool,
                                               from: 50, every: 40, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasSiteHandover, createdAt: createdAt, turns: turns,
                                  duration: duration, stage: .ready, speakers: true,
                                  persons: ["S1": .karan, "S2": .liam])
        file(r, in: space, byHand: false, tag: tag)
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 0,
                      vector: SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 34), label: .autoLabelled,
                      profile: karan)
        canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 3,
                      vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 31), label: .autoLabelled,
                      profile: liam)
        try canvasSummary(
            r, mbp: mbp, title: Seeds.Canvas.siteHandoverTitle,
            overview: "Karan walks through the handover checklist for the site office. Two items stay open: the access cards, which security issues on Monday, and the as-built drawings, due from the surveyor by Friday.",
            keyPoints: ["Access cards – Security issues them on Monday morning and needs the names today.",
                        "As-built drawings – Due from the surveyor by Friday."],
            decisions: ["The handover goes ahead on Monday."],
            actionItems: [RecordingSummary.ActionItem(text: "Send the names to security today", owner: "Liam"),
                          RecordingSummary.ActionItem(text: "Chase the surveyor for the drawings", owner: "Karan")])

        // Liam's and Karan's samples from this recording (Karan's "Close" group, heard on the iPhone).
        addSample(to: liam, vector: SyntheticVoices.base(.liam), origin: .named, added: createdAt.addingTimeInterval(duration + 120),
                  seconds: 12.0, recording: r.id, key: "S2", clip: TimeRange(start: 11.1, end: 15.6),
                  quote: "Sounds good. Start with the access cards, because that one held us up last time.")
        addSample(to: karan, vector: SyntheticVoices.mix([(.karan, 0.6)], setting: (58, 0.7), variant: 36),
                  origin: .named, added: createdAt.addingTimeInterval(duration + 130), seconds: 14.0, recording: r.id,
                  key: "S1", clip: TimeRange(start: 4.1, end: 9.3),
                  quote: "Thanks for coming out. I want to go down the checklist", channel: CaptureChannel.iphone)
    }

    /// Yesterday 11:30 am: Liam (S1), Karan (S2), Priya (S3, named before she needed a new sample) and an unnamed
    /// Speaker 4 (the third of People's three unnamed voices).
    mutating func canvasWeeklySync(createdAt: Date, space: Folder?, liam: VoiceProfile, karan: VoiceProfile,
                                   priya: VoiceProfile, mbp: LibraryDevice) throws {
        let duration = Seeds.Canvas.weeklySyncDuration
        let turns = CanvasContent.conversation(CanvasContent.weeklyOpening, pool: CanvasContent.weeklyPool,
                                               from: 60, every: 45, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasWeeklySync, createdAt: createdAt, turns: turns,
                                  duration: duration, stage: .ready, speakers: true,
                                  persons: ["S1": .liam, "S2": .karan, "S3": .stranger, "S4": .stranger])
        file(r, in: space, byHand: false, tag: nil)
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 3,
                      vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 32), label: .autoLabelled,
                      profile: liam)
        canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 0,
                      vector: SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 35), label: .autoLabelled,
                      profile: karan)
        canvasSpeaker(r, turns, key: "S3", ordinal: 3, slot: 2,
                      vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (62, 0.8), variant: 42), label: .named,
                      profile: priya)
        canvasSpeaker(r, turns, key: "S4", ordinal: 4, slot: 4,
                      vector: SyntheticVoices.mix([(.stranger, 0.3)], setting: (59, 0.6), variant: 51), label: .unnamed)
        try canvasSummary(
            r, mbp: mbp, title: Seeds.Canvas.weeklySyncTitle,
            overview: "The pipeline migration moves to next sprint. Priya takes the cost report; Karan follows up the access request.",
            keyPoints: ["The test environment isn't ready, so the migration waits a sprint.",
                        "Legal wants one change to the supplier contract's payment terms."],
            decisions: ["The pipeline migration moves to next sprint."],
            actionItems: [RecordingSummary.ActionItem(text: "Draft the cost report by Thursday", owner: "Priya"),
                          RecordingSummary.ActionItem(text: "Follow up the access request with IT", owner: "Karan")])

        addSample(to: liam, vector: SyntheticVoices.base(.liam), origin: .confirmed,
                  added: createdAt.addingTimeInterval(duration + 120), seconds: 11.0, recording: r.id, key: "S1",
                  clip: TimeRange(start: 3.1, end: 6.6), quote: "Morning, everyone. Let’s start with the pipeline migration.")
        addSample(to: karan, vector: SyntheticVoices.mix([(.karan, 0.6)], setting: (58, 0.7), variant: 37),
                  origin: .confirmed, added: createdAt.addingTimeInterval(duration + 130), seconds: 7.0,
                  recording: r.id, key: "S2", clip: TimeRange(start: 33.1, end: 36.5),
                  quote: "Security has the list.", channel: CaptureChannel.iphone)
        addSample(to: priya, vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (62, 0.8), variant: 41),
                  origin: .named, added: createdAt.addingTimeInterval(duration + 140), seconds: 12.5, recording: r.id,
                  key: "S3", clip: TimeRange(start: 8.1, end: 13.0),
                  quote: "It won’t make this sprint. The test environment still isn’t ready")

        // Karan's second group: three samples heard through Mac audio on the Mac, from calls whose recordings are not
        // in this library (the boards' "Call with the council planner" and others), so they show without playing.
        let macSamples: [(SampleOrigin, Double, TimeRange, String, Int)] = [
            (.confirmed, 12.0, TimeRange(start: 2.0, end: 14.0), "Can you hear me all right on this?", 38),
            (.strongMatch, 16.0, TimeRange(start: 20.0, end: 36.0), "The surveyor has promised them by Friday.", 39),
            // The board says "short sample 0:06": the clip is 6 s, but an automatic sample needs 10 s of speech.
            (.strongMatch, 10.4, TimeRange(start: 40.0, end: 46.0), "I’ll chase him tomorrow.", 40),
        ]
        for (k, s) in macSamples.enumerated() {
            let sample = addSample(to: karan, vector: SyntheticVoices.mix([(.karan, 0.6)], setting: (60, 0.7), variant: s.4),
                                   origin: s.0, added: Seeds.Dates.date(24, 15, k), seconds: s.1,
                                   recording: Seeds.ID.goneRecording, key: "S2", clip: s.2, quote: s.3,
                                   channel: CaptureChannel.mac)
            sample.captureInput = CaptureDetail.Input.systemAudio
        }
    }

    /// Yesterday 9:05 am: Liam (S1) and Sam (S2) choosing kitchen tiles.
    mutating func canvasKitchenTiles(createdAt: Date, space: Folder?, tag: Tag?, liam: VoiceProfile,
                                     sam: VoiceProfile, mbp: LibraryDevice) throws {
        let duration = Seeds.Canvas.kitchenTilesDuration
        let turns = CanvasContent.conversation(CanvasContent.tilesOpening, pool: CanvasContent.tilesPool,
                                               from: 40, every: 30, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasKitchenTiles, createdAt: createdAt, turns: turns,
                                  duration: duration, stage: .ready, speakers: true,
                                  persons: ["S1": .liam, "S2": .stranger])
        file(r, in: space, byHand: false, tag: tag)
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 3,
                      vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 33), label: .autoLabelled,
                      profile: liam)
        canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 1,
                      vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (56, 0.8), variant: 48),
                      label: .autoLabelled, profile: sam)
        try canvasSummary(r, mbp: mbp, title: Seeds.Canvas.kitchenTilesTitle,
                          overview: "Sam recommends the matte tile with a darker grout. The splashback takes two days plus a day to cure.",
                          decisions: ["The matte tile, one shade darker on the grout."],
                          actionItems: [RecordingSummary.ActionItem(text: "Order the tiles today", owner: "Sam")])
        for (k, variant) in [46, 47].enumerated() {
            addSample(to: sam, vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (56, 0.8), variant: variant),
                      origin: k == 0 ? .named : .confirmed, added: createdAt.addingTimeInterval(duration + 60 + Double(k)),
                      seconds: k == 0 ? 12.2 : 10.6, recording: r.id, key: "S2",
                      clip: k == 0 ? TimeRange(start: 3.1, end: 8.0) : TimeRange(start: 18.1, end: 23.0),
                      quote: k == 0 ? "These are the three tiles I’d look at for the kitchen."
                                    : "It works with the pale stone.")
        }
    }

    /// Six days ago 7:30 pm: the Footy club committee, Liam (S1), Mei (S2) and an unnamed "Speaker 3".
    mutating func canvasCommittee(createdAt: Date, space: Folder?, liam: VoiceProfile, mei: VoiceProfile,
                                  mbp: LibraryDevice) throws {
        let duration = Seeds.Canvas.committeeDuration
        let turns = CanvasContent.conversation(CanvasContent.committeeOpening, pool: CanvasContent.committeePool,
                                               from: 50, every: 35, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasCommittee, createdAt: createdAt, turns: turns,
                                  duration: duration, stage: .ready, speakers: true,
                                  persons: ["S1": .liam, "S2": .stranger, "S3": .stranger])
        file(r, in: space, byHand: true, tag: nil)
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 3,
                      vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 52), label: .autoLabelled,
                      profile: liam)
        canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 5,
                      vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (63, 0.8), variant: 45),
                      label: .autoLabelled, profile: mei)
        canvasSpeaker(r, turns, key: "S3", ordinal: 3, slot: 2,
                      vector: SyntheticVoices.mix([(.stranger, 0.4)], setting: (61, 0.6), variant: 50), label: .unnamed)
        try canvasSummary(r, mbp: mbp, title: Seeds.Canvas.committeeTitle,
                          overview: "The end-of-season dinner is booked; numbers are due by the first. The new jumpers take four weeks once ordered.",
                          actionItems: [RecordingSummary.ActionItem(text: "Do the dinner list", owner: "Liam"),
                                        RecordingSummary.ActionItem(text: "Put in the ground booking form", owner: "Liam")])
        for (k, variant) in [43, 44].enumerated() {
            addSample(to: mei, vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (63, 0.8), variant: variant),
                      origin: k == 0 ? .named : .confirmed, added: createdAt.addingTimeInterval(duration + 60 + Double(k)),
                      seconds: k == 0 ? 11.8 : 10.3, recording: r.id, key: "S2",
                      clip: k == 0 ? TimeRange(start: 12.1, end: 17.5) : TimeRange(start: 35.1, end: 39.0),
                      quote: k == 0 ? "The dinner is booked for the last Saturday of the season."
                                    : "The sponsor signed off the design.")
        }
        addSample(to: liam, vector: SyntheticVoices.base(.liam), origin: .confirmed,
                  added: createdAt.addingTimeInterval(duration + 120), seconds: 14.1, recording: r.id, key: "S1",
                  clip: TimeRange(start: 3.1, end: 10.0),
                  quote: "Thanks for staying back. Three things tonight")
    }

    /// Dana (nothing shared, no voice) and Sam (linked to his voice: all of Work at the transcript level, and the site
    /// handover at the summary level, as S-iPhone-Person shows). Whether Sam accepted lives in iCloud
    /// (`FakeCloud.canvasSharing`).
    func canvasSharingRows(sam: VoiceProfile) {
        let made = Seeds.Dates.date(30, 10, 5)
        let samPerson = SharePerson(id: Seeds.ID.canvasSamPerson, label: "Sam", senderName: FakeCloud.ownerSenderName,
                                    createdAt: made)
        samPerson.voiceProfileID = sam.id
        context.insert(samPerson)
        context.insert(SharePerson(id: Seeds.ID.canvasDanaPerson, label: "Dana", senderName: FakeCloud.ownerSenderName,
                                   createdAt: made.addingTimeInterval(600)))
        context.insert(ShareRule(id: Seeds.ID.canvasSamRuleWork, personID: Seeds.ID.canvasSamPerson,
                                 targetKindRaw: ShareTarget.Kind.tag.rawValue, targetID: Seeds.ID.spaceWork,
                                 tagNameKey: Folder.nameKey("Work"), levelRaw: ShareLevel.transcript.rawValue,
                                 createdAt: made))
        context.insert(ShareRule(id: Seeds.ID.canvasSamRuleHandover, personID: Seeds.ID.canvasSamPerson,
                                 targetKindRaw: ShareTarget.Kind.recording.rawValue,
                                 targetID: Seeds.ID.canvasSiteHandover, tagNameKey: nil,
                                 levelRaw: ShareLevel.summary.rawValue, createdAt: made.addingTimeInterval(1)))
    }
}

// MARK: - Words

/// What the canvas recordings say. The openings are the boards' words (curly apostrophes as the boards print them);
/// the rest is invented plain talk that runs each recording to its length.
enum CanvasContent {
    typealias Line = (key: SpeakerKey, start: TimeInterval, text: String)

    /// One turn per line, each as long as its words take (0.3 s a word and 0.3 s), cut 0.15 s before the next line
    /// starts and 0.1 s before the end.
    static func timed(_ lines: [Line], duration: TimeInterval) -> [ScriptTurn] {
        lines.enumerated().map { i, line in
            let words = Double(line.text.split(separator: " ").count)
            let limit = i + 1 < lines.count ? lines[i + 1].start - 0.15 : duration - 0.1
            let end = Swift.max(line.start + 0.5, Swift.min(line.start + words * 0.3 + 0.3, limit))
            return ScriptTurn(key: line.key, segment: TimeRange(start: line.start, end: end), text: line.text)
        }
    }

    /// `opening`, then `pool` round and round from `from`, one line every `every` seconds, until 8 s before the end.
    static func conversation(_ opening: [Line], pool: [(SpeakerKey, String)], from: TimeInterval,
                             every: TimeInterval, duration: TimeInterval) -> [ScriptTurn] {
        var lines = opening
        var start = from, k = 0
        while start < duration - 8 {
            let (key, text) = pool[k % pool.count]
            lines.append((key, start, text))
            start += every
            k += 1
        }
        return timed(lines, duration: duration)
    }

    /// Physio appointment: Liam (S1) and the physio (S2, 14 turns), with quiet stretches while he does the exercises.
    static let physio: [Line] = [
        ("S2", 4, "Come in and have a seat. How has the knee been since last time?"),
        ("S1", 11, "Better. The stairs are fine now, but it still aches after a long run."),
        ("S2", 20, "That’s normal at this stage. Lie back and let’s see how it bends."),
        ("S2", 140, "Good. Now straighten it all the way for me."),
        ("S1", 150, "That feels a bit tight right at the end."),
        ("S2", 236, "The knee is tracking well."),
        ("S2", 300, "Stand on the left leg and lower yourself slowly, like a half squat."),
        ("S1", 330, "Like this? It wobbles a bit on the way down."),
        ("S2", 338, "That wobble is what we’re working on. Keep the knee over your second toe."),
        ("S2", 520, "Add the single-leg work twice a week."),
        ("S1", 527, "Twice a week on top of the running. Got it."),
        ("S2", 700, "Let’s try a few step-downs from the low box."),
        ("S1", 760, "Those are harder than they look."),
        ("S2", 900, "Your strength on that side has come back nicely since the last visit."),
        ("S2", 1040, "Ice it after the long run if it swells, not before."),
        ("S1", 1050, "Should I still wear the brace?"),
        ("S2", 1056, "Only on trail runs. On the road you don’t need it any more."),
        ("S2", 1300, "I’ll write the exercises up and send them through this afternoon."),
        ("S1", 1310, "Great, thanks. When should I come back?"),
        ("S2", 1316, "Book a review in a month, and call me if the swelling comes back."),
        ("S2", 1560, "That’s us for today. Take it easy on the stairs at work."),
        ("S1", 1568, "Will do. Thanks again."),
    ]

    /// Site handover with Karan: Karan (S1) and Liam (S2), the transcript boards' five turns first.
    static let handoverOpening: [Line] = [
        ("S1", 4, "Thanks for coming out. I want to go down the checklist so nothing gets missed before Monday."),
        ("S2", 11, "Sounds good. Start with the access cards, because that one held us up last time."),
        ("S1", 19, "Security has the list. They issue the cards on Monday morning, so we need names to them today."),
        ("S2", 31, "I’ll send the names after this. What about the as-built drawings?"),
        ("S1", 38, "The surveyor has promised them by Friday. I’ll chase him tomorrow if nothing has come through."),
    ]
    static let handoverPool: [(SpeakerKey, String)] = [
        ("S2", "Next is the site office keys. Who holds the spares?"),
        ("S1", "There are two sets. One stays in the lockbox and the other comes to you."),
        ("S2", "Good. Are the fire extinguishers tagged for this month?"),
        ("S1", "All tagged last week. The certificate is in the folder by the door."),
        ("S2", "And the snag list from the walk-through?"),
        ("S1", "Down to six items. None of them stop the handover."),
        ("S2", "Let’s note them in the handover pack so the client sees them."),
        ("S1", "I’ll add photos of each one this afternoon."),
    ]

    /// Weekly sync: Liam (S1), Karan (S2), Priya (S3) and Speaker 4.
    static let weeklyOpening: [Line] = [
        ("S1", 3, "Morning, everyone. Let’s start with the pipeline migration."),
        ("S3", 8, "It won’t make this sprint. The test environment still isn’t ready, so I’d move it to the next one."),
        ("S1", 19, "Agreed, it moves to next sprint. Priya, can you take the cost report?"),
        ("S3", 26, "Yes, I’ll take the cost report and have a draft by Thursday."),
        ("S2", 33, "I’ll follow up the access request with IT this afternoon."),
        ("S4", 40, "I can help with the test environment if that frees things up."),
    ]
    static let weeklyPool: [(SpeakerKey, String)] = [
        ("S1", "Next item. Where are we on the supplier contract?"),
        ("S2", "Legal has the draft. They want one change to the payment terms."),
        ("S3", "The cost report will show whether we can live with that change."),
        ("S4", "I’ll set up the test accounts once the environment is back."),
        ("S1", "Good. Is anything blocking anyone this week?"),
        ("S2", "Only the access request, and that should clear today."),
        ("S3", "I need last month’s invoices to finish the cost report."),
        ("S4", "I can pull the invoices from the shared drive for you."),
    ]

    /// Kitchen tiles with Sam: Liam (S1) and Sam (S2).
    static let tilesOpening: [Line] = [
        ("S2", 3, "These are the three tiles I’d look at for the kitchen. The matte one hides marks best."),
        ("S1", 11, "I like the matte one. How does it go with the benchtop?"),
        ("S2", 18, "It works with the pale stone. Go one shade darker on the grout so it doesn’t stain."),
    ]
    static let tilesPool: [(SpeakerKey, String)] = [
        ("S1", "How long does the splashback take once the tiles are here?"),
        ("S2", "Two days, then a day for the grout to cure before you use the sink."),
        ("S1", "Can we do it the week after next?"),
        ("S2", "That works. I’ll order the tiles today so they’re here in time."),
    ]

    /// Footy club committee: Liam (S1), Mei (S2) and Speaker 3.
    static let committeeOpening: [Line] = [
        ("S1", 3, "Thanks for staying back. Three things tonight: the dinner, the new jumpers and the ground booking."),
        ("S2", 12, "The dinner is booked for the last Saturday of the season. We need numbers by the first."),
        ("S3", 21, "I can collect the money at training if someone does the list."),
        ("S1", 29, "I’ll do the list. Mei, where are the jumpers at?"),
        ("S2", 35, "The sponsor signed off the design. They take four weeks once we order."),
    ]
    static let committeePool: [(SpeakerKey, String)] = [
        ("S3", "The council wants the ground booking for next season in before Christmas."),
        ("S1", "I’ll put the form in this week. Same nights as this year?"),
        ("S2", "Tuesday and Thursday, and Sunday mornings for the juniors."),
        ("S3", "We should ask for lights on the back oval as well."),
        ("S1", "Good idea. I’ll add it to the form and see what they say."),
        ("S2", "Last thing: the canteen roster still has gaps in March."),
    ]

    /// Sam's "Quote for the deck" (in Sam's own library, `canvasSharing`): Sam (S1) and a client he has not named (S2).
    static let quoteOpening: [Line] = [
        ("S1", 3, "This is the quote for the deck. I’ve priced it two ways: hardwood and composite."),
        ("S2", 12, "What’s the difference over the whole job?"),
        ("S1", 17, "Hardwood is about a fifth more, and it needs oiling every year."),
        ("S1", 27, "For the stairs I’d go composite. It won’t split and it stays less slippery in the wet."),
    ]
    static let quotePool: [(SpeakerKey, String)] = [
        ("S2", "And the boards on the main deck?"),
        ("S1", "Composite there too, so it all matches and wears the same."),
        ("S2", "How long would the whole job take?"),
        ("S1", "About two weeks, weather permitting."),
    ]
}
