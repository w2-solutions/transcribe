import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

public extension FakeCloud {
    /// The `canvas` seed's sharing, as the redesign boards draw it (`TRANSCRIBE_SHARING=canvas` with
    /// `TRANSCRIBE_SEED=canvas`, UI-test runs only, like every sharing scenario): sync on; Sam has accepted the zone this
    /// account shares with him (the seed's rules: all of Work, and the site handover); and Sam shares his "Quote for the
    /// deck" (today 11:05 am, 18 min, transcript and summary) with this account, accepted before, so it shows on the
    /// timeline under All, marked From Sam. Dana has nothing shared, so she has no zone. The people and rules are the
    /// seed's (`SeedBuilder.canvasSharingRows`); this adds only what lives in iCloud and the sender row.
    /// Karan Mehta's addresses in the invite UI test (`FakeContacts` canvas book), and the account his email finds.
    static let canvasKaranPhone = "+61 412 555 018"
    static let canvasKaranEmail = "karan@northside.build"
    static let canvasKaranAccount = "karan-account"

    @MainActor static func canvasSharing(clock: AppClock) -> FakeSharingSetup {
        let account = uiTestAccount
        let now = clock.now
        var state = FakeSharingState()
        let ownZone = ShareZoneName.zoneName(personID: Seeds.ID.canvasSamPerson)
        state.zones[account] = [
            ownZone: shareZone(incarnation: 1, now: now, url: 1,
                               participants: [samAccount: .init(acceptance: .accepted, permission: .readOnly)]),
        ]
        state.feeds[samAccount] = feed([SharedZoneID(zoneName: ownZone, ownerName: account)])

        let samZone = ShareZoneName.zoneName(personID: Seeds.ID.canvasSamsRecipientPerson)
        var zone = shareZone(incarnation: 2, now: now, url: 2,
                             participants: [account: .init(acceptance: .accepted, permission: .readOnly)])
        for record in canvasSamRecords(clock: clock).records {
            zone.save(name: record.name, type: record.type, fields: record.fields, now: now)
        }
        state.zones[samAccount] = [samZone: zone]
        state.feeds[account] = feed([SharedZoneID(zoneName: samZone, ownerName: samAccount)])
        state.incarnation = 2
        state.urlCounter = 2
        // Release 2's invite (`InviteContactTests`): Apple finds an Apple Account for Karan's work email only, so his
        // mobile number reads "No Apple Account found" first.
        state.appleAccounts[InviteAddress.email(canvasKaranEmail).lookupValue] = canvasKaranAccount

        let cloud = FakeCloud(accounts: [account: []], sharing: state)
        let sync = FakeSyncSetup(transport: FakeTransport(cloud: cloud, account: account), startsOn: true)
        return FakeSharingSetup(sync: sync,
                                shareTransport: FakeShareTransport(cloud: cloud, account: account, installID: "test-device"),
                                desk: FakeInviteDesk(cloud: cloud, owner: account), senders: [(samAccount, samZone)])
    }

    /// What Sam's iPhone wrote into the zone he shares with this account: `info` and "Quote for the deck" at the
    /// transcript level, with Sam's summary, projected from a library of his own (Sam as "You", and a client he has
    /// not named).
    @MainActor internal static func canvasSamRecords(clock: AppClock) -> SenderRecords {
        let createdAt = Seeds.Canvas.at(0, 11, 5, now: clock.now)
        return senderRecords(senderName: "Sam", personID: Seeds.ID.canvasSamsRecipientPerson, device: "sam-iphone",
                             clock: clock, seed: .empty, shares: [(Seeds.ID.canvasQuoteForTheDeck, .transcript)],
                             summaries: [:], titles: [:], createdAt: [:], audioOf: nil,
                             then: { context, paths in
            var s = SeedBuilder(context: context, paths: paths)
            try s.canvasSamsQuote(createdAt: createdAt)
            try context.save()
        })
    }
}

extension SeedBuilder {
    /// Sam's own "Quote for the deck" (in Sam's library, for `FakeCloud.canvasSharing`): Sam (S1, his own voice) and
    /// an unnamed client (S2), 18 min, with the summary the timeline row shows.
    mutating func canvasSamsQuote(createdAt: Date) throws {
        let sam = VoiceProfile(id: Seeds.ID.canvasSam, name: "Sam", colourSlot: 1, embeddingModelKey: Self.modelKey,
                               now: Seeds.Dates.date(30, 10, 0))
        sam.isMe = true
        context.insert(sam)
        let duration = Seeds.Canvas.quoteDuration
        let turns = CanvasContent.conversation(CanvasContent.quoteOpening, pool: CanvasContent.quotePool,
                                               from: 45, every: 40, duration: duration)
        let r = try makeRecording(id: Seeds.ID.canvasQuoteForTheDeck, createdAt: createdAt, turns: turns,
                                  duration: duration, stage: .ready, speakers: true,
                                  persons: ["S1": .stranger, "S2": .karan])
        r.title = Seeds.Canvas.quoteTitle
        canvasSpeaker(r, turns, key: "S1", ordinal: 1, slot: 1,
                      vector: SyntheticVoices.mix([(.stranger, 0.5)], setting: (56, 0.8), variant: 48),
                      label: .named, profile: sam)
        canvasSpeaker(r, turns, key: "S2", ordinal: 2, slot: 0,
                      vector: SyntheticVoices.vector(near: .karan, cosine: 0.3, variant: 47), label: .unnamed)
        let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.iphone, provider: "apple",
                                             model: "apple.core3", inputs: SummaryInputs.make(r).hash, promptVersion: 1,
                                             madeAt: createdAt.addingTimeInterval(duration + 60), how: .auto)
        try setSummary(r, .ready(
            title: Seeds.Canvas.quoteTitle,
            overview: "Sam prices the hardwood option against composite and recommends composite for the stairs.",
            keyPoints: ["Hardwood is about a fifth more and needs oiling every year.",
                        "Composite won't split and stays less slippery in the wet."],
            decisions: ["Composite for the stairs and the main deck."],
            method: .structured, by: by))
    }
}
