import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

/// A fake sharing scenario ready to run (`TRANSCRIBE_SHARING=<scenario>`, `sharing-ui.md` "Testing"): the sync setup on
/// a fake cloud that also holds share zones, shares and participants; a share transport on the same cloud and account;
/// and the desk the fake invitation sheet uses. UI tests and fake-engine runs never touch CloudKit.
public struct FakeSharingSetup: Sendable {
    public let sync: FakeSyncSetup
    public let shareTransport: FakeShareTransport
    public let desk: FakeInviteDesk
    /// The sender rows this device's `Sharing.store` starts with (the recipient's), so its first fetch runs with sync
    /// off, as on a device that accepted before.
    let senders: [(ownerName: String, zoneName: String)]

    /// Writes the recipient's sender rows into `Sharing.store` (in memory for UI tests) before the first fetch.
    @MainActor public func prepare(sharingStore: SharingStore) throws {
        let scope = SharingScope(accountHash: FakeCloud.uiTestAccount, environment: nil)
        for s in senders {
            try sharingStore.updateSender(scope, ownerKey: SharedZoneID.ownerKey(ownerName: s.ownerName),
                                          zoneName: s.zoneName) { $0.ownerName = s.ownerName }
        }
    }

    /// `TRANSCRIBE_SHARING_WITHDRAW`: the sender of `recipient` stops sharing (every participant sees the zone deleted).
    public func withdraw() async {
        for s in senders { await desk.cloud.stopSharing(owner: s.ownerName, zoneName: s.zoneName) }
    }

    /// `TRANSCRIBE_SHARING_WITHDRAW_ONE`: Sam un-shares only D in `recipient` (its `xr.` and `xa.` deleted, as the
    /// owner's pass does), so the next fetch removes that one copy and Sam stays.
    public func withdrawOne() async {
        guard let sam = senders.first(where: { $0.ownerName == FakeCloud.samAccount }) else { return }
        for name in [ShareRecordName.audio(Seeds.ID.recordingD), .recording(Seeds.ID.recordingD)] {
            await desk.cloud.injectShareDelete(owner: sam.ownerName, zoneName: sam.zoneName, name: name.name)
        }
    }

    /// `TRANSCRIBE_SHARING_LOWER_ONE`: Sam lowers only A in `recipient` to the summary level (A's `xr.` projected
    /// again from Sam's library with that rule, as the owner's pass would write it), so the next fetch keeps A with
    /// Sam's summary and no transcript.
    @MainActor public func lowerOne(clock: AppClock) async {
        guard let sam = senders.first(where: { $0.ownerName == FakeCloud.samAccount }) else { return }
        let name = ShareRecordName.recording(Seeds.ID.recordingA).name
        guard let record = FakeCloud.samRecords(clock: clock, withAudio: true, summaryOfB: false,
                                                lowered: [Seeds.ID.recordingA])
            .records.first(where: { $0.name == name }) else { return }
        await desk.cloud.injectShareRecord(owner: sam.ownerName, zoneName: sam.zoneName, name: name, type: record.type,
                                           fields: record.fields)
    }
}

/// What the fake invitation sheet does (DEBUG test runs): it invites a participant to the owner's zone, and may accept
/// for them, as the system sharing UI and the other person's device would. The participant's account is derived from
/// the zone, so each person is one other account.
public struct FakeInviteDesk: Sendable {
    public let cloud: FakeCloud
    public let owner: String

    public init(cloud: FakeCloud, owner: String) { self.cloud = cloud; self.owner = owner }

    /// The other account a person's zone is shared with.
    public static func participant(zoneName: String) -> String { "invitee-" + zoneName }

    /// Invites the zone's participant (pending, read-only); with `accept`, they accept at once.
    public func invite(zoneName: String, accept: Bool) async {
        let account = Self.participant(zoneName: zoneName)
        await cloud.invite(owner: owner, zoneName: zoneName, participant: account)
        if accept { await cloud.acceptShare(participant: account, owner: owner, zoneName: zoneName) }
    }

    /// The owner stops sharing in the system UI (the share is deleted; the zone stays).
    public func stopSharing(zoneName: String) async {
        await cloud.stopSharing(owner: owner, zoneName: zoneName)
    }
}

public extension FakeCloud {
    /// The other people's accounts of the sharing scenarios.
    static let samAccount = "sam-account"
    static let priyaAccount = "priya-account"
    static let alexAccount = "alex-account"
    /// `owner`'s people: Sam (accepted) and Alex (invited).
    static let samPersonID = UUID(uuidString: "E0000000-0000-4000-8000-000000000001")!
    static let alexPersonID = UUID(uuidString: "E0000000-0000-4000-8000-000000000002")!
    /// `recipient`: the person Sam made for this account in Sam's own library (names Sam's zone).
    static let recipientPersonID = UUID(uuidString: "E0000000-0000-4000-8000-0000000000AA")!
    /// `recipient`: the person Priya made for this account in her own library (names Priya's zone).
    static let priyaRecipientPersonID = UUID(uuidString: "E0000000-0000-4000-8000-0000000000AB")!
    /// The title of the recording Priya shares (`recipient`).
    static let priyaRecordingTitle = "Budget review"
    /// The link of Sam's share with this account (`recipient`, `recipientInvited`), as a pasted invitation.
    static let samShareLink = URL(string: ShareInvitation.linkPrefix + String(format: "0fake%06d", 1))!

    /// The invitation a UI-test run finds waiting (`TRANSCRIBE_SHARE_INVITE`, `sharing-ui.md` "Testing"): Sam's share
    /// with this account (`pending`; accepting works in `recipientInvited`, and changes nothing in `recipient`), this
    /// account's own share (`ownShare`, known up front as the system's metadata says it), or a share that has ended
    /// (`ended`, likewise known up front): the accept sheet says so with no Accept button.
    static func fakeInvitation(_ invite: FakeShareInvite) -> ShareInvitation {
        switch invite {
        case .pending:
            .fake(ownerAccount: samAccount, zoneName: ShareZoneName.zoneName(personID: recipientPersonID),
                  ownerName: "Sam", url: samShareLink)
        case .ownShare:
            .fake(ownerAccount: uiTestAccount, zoneName: ShareZoneName.zoneName(personID: samPersonID),
                  ownerName: ownerSenderName, isOwnShare: true)
        case .ended:
            .fake(ownerAccount: samAccount, zoneName: ShareZoneName.zoneName(personID: UUID(uuidString:
                "E0000000-0000-4000-8000-0000000000EE")!), ownerName: "Sam", isEnded: true)
        }
    }

    /// The w2solutions.ai invite link a UI-test run opens at launch (`TRANSCRIBE_INVITE_LINK`): Sam's share link
    /// (`samShareLink`) as `InviteLink` makes it (`pending`; accepting works in `recipientInvited`), or the invite page
    /// with a token that decodes to "not-a-link" (`notAnInvite`).
    static func fakeInviteLink(_ link: FakeInviteLink) -> URL {
        switch link {
        case .pending:
            InviteLink.url(forShare: samShareLink)!
        case .notAnInvite:
            URL(string: "https://" + InviteLink.host + InviteLink.path + "?t=bm90LWEtbGluaw")!
        }
    }

    /// The owner's name as the people see it.
    static let ownerSenderName = "Liam"
    /// The title of the summary Sam made of A (`recipient`).
    static let samSummaryTitle = "Planning the site visit"

    /// The scenario's cloud, transports and store preparation (`sharing-ui.md` "Scenarios").
    @MainActor static func sharingScenario(_ scenario: FakeSharingScenario, clock: AppClock) -> FakeSharingSetup {
        let account = uiTestAccount
        var state = FakeSharingState()
        var audio: [String: [StoredAudio]] = [:]
        var audioShares = FakeAudioShareState()
        var senders: [(ownerName: String, zoneName: String)] = []
        let now = clock.now
        let startsOn: Bool
        var prepareStore: @MainActor @Sendable (ModelContext, Date) throws -> Void = { _, _ in }
        switch scenario {
        case .canvas:
            // Its own cloud, people and sender (`FakeCloud+CanvasSharing.swift`), run with the `canvas` seed.
            return canvasSharing(clock: clock)
        case .owner, .ownerSyncOff, .ownerQuota:
            // Sam accepted Liam's share; Alex was invited and has not accepted. The zones hold no copies yet: the
            // owner's first pass writes them.
            state.zones[account] = [
                ShareZoneName.zoneName(personID: samPersonID):
                    shareZone(incarnation: 1, now: now, url: 1,
                              participants: [samAccount: .init(acceptance: .accepted, permission: .readOnly)]),
                ShareZoneName.zoneName(personID: alexPersonID):
                    shareZone(incarnation: 2, now: now, url: 2,
                              participants: [alexAccount: .init(acceptance: .pending, permission: .readOnly)]),
            ]
            state.incarnation = 2
            state.urlCounter = 2
            state.feeds[samAccount] = feed([SharedZoneID(zoneName: ShareZoneName.zoneName(personID: samPersonID),
                                                         ownerName: account)])
            if scenario == .ownerQuota { state.quota = 1 }
            startsOn = scenario != .ownerSyncOff
            prepareStore = { context, now in try Self.insertOwnerPeople(context, now: now) }
        case .recipient, .recipientInvited, .recipientBoth:
            // Sam shares A (transcript and summary, with Sam's summary), B (transcript, no summary) and C (summary
            // only) with this account. `recipient`: accepted before, Sam's D at the audio level with its audio in
            // iCloud, and Priya shares her "Budget review" too. `recipientBoth`: `recipient` with Sam's later summary
            // of B and this account's own summary of B made before it. `recipientInvited`: A, B and C, invited only
            // (pending), so the share is accepted from an invitation or a pasted link.
            let accepted = scenario != .recipientInvited
            let zone = ShareZoneName.zoneName(personID: recipientPersonID)
            var z = shareZone(incarnation: 1, now: now, url: 1,
                              participants: [account: .init(acceptance: accepted ? .accepted : .pending,
                                                            permission: .readOnly)])
            let sam = samRecords(clock: clock, withAudio: accepted, summaryOfB: scenario == .recipientBoth)
            for record in sam.records {
                z.save(name: record.name, type: record.type, fields: record.fields, now: now)
            }
            if let blob = sam.audio {
                // D's audio is Sam's one copy: in Sam's `Audio` zone, with a record-level share this account is on
                // (pending: its device accepts silently before the first download).
                audio[samAccount] = [blob]
                audioShares.urlCounter = 1
                audioShares.links[samAccount] = [blob.descriptor.recordingID: samAudioLink]
                audioShares.shares[samAccount] = [blob.descriptor.recordingID: FakeRecordShare(
                    url: samAudioLink,
                    participants: [account: .init(acceptance: .pending, permission: .readOnly)],
                    identityUnreadable: false)]
            }
            if scenario == .recipientBoth {
                prepareStore = { context, now in try Self.insertOwnSummaryOfB(context, now: now) }
            }
            state.zones[samAccount] = [zone: z]
            state.incarnation = 1
            state.urlCounter = 1
            if accepted {
                let priyaZone = ShareZoneName.zoneName(personID: priyaRecipientPersonID)
                var p = shareZone(incarnation: 2, now: now, url: 2,
                                  participants: [account: .init(acceptance: .accepted, permission: .readOnly)])
                for record in priyaRecords(clock: clock).records {
                    p.save(name: record.name, type: record.type, fields: record.fields, now: now)
                }
                state.zones[priyaAccount] = [priyaZone: p]
                state.incarnation = 2
                state.urlCounter = 2
                state.feeds[account] = feed([SharedZoneID(zoneName: zone, ownerName: samAccount),
                                             SharedZoneID(zoneName: priyaZone, ownerName: priyaAccount)])
                senders = [(samAccount, zone), (priyaAccount, priyaZone)]
            }
            startsOn = false
        }
        let cloud = FakeCloud(accounts: [account: []], audio: audio, sharing: state, audioShares: audioShares)
        let sync = FakeSyncSetup(transport: FakeTransport(cloud: cloud, account: account), startsOn: startsOn,
                                 prepareStore: prepareStore)
        return FakeSharingSetup(sync: sync,
                                shareTransport: FakeShareTransport(cloud: cloud, account: account, installID: "test-device"),
                                desk: FakeInviteDesk(cloud: cloud, owner: account), senders: senders)
    }

    // MARK: Building blocks

    internal static func shareZone(incarnation: Int, now: Date, url: Int,
                                  participants: [String: FakeShareParticipant]) -> FakeShareZone {
        var zone = FakeShareZone(incarnation: incarnation, created: now)
        let link = URL(string: ShareInvitation.linkPrefix + String(format: "0fake%06d", url))!
        zone.share = FakeShare(url: link, publicPermission: .none, participants: participants)
        zone.save(name: zoneShareName, type: zoneShareType, fields: [:], now: now)
        return zone
    }

    internal static func feed(_ zones: [SharedZoneID]) -> SharedFeed {
        var feed = SharedFeed()
        for zone in zones {
            feed.seq += 1
            feed.zones[zone] = (feed.seq, nil)
        }
        return feed
    }

    /// `owner`'s people and rules, as this device's own: Sam gets 💼 Work at the transcript level and A at the audio
    /// level; Alex gets B at the summary level. Plain ids, so they resolve once the `library` seed is in.
    @MainActor private static func insertOwnerPeople(_ context: ModelContext, now: Date) throws {
        let made = Seeds.Dates.tagWork
        context.insert(SharePerson(id: samPersonID, label: "Sam", senderName: ownerSenderName, createdAt: made))
        context.insert(SharePerson(id: alexPersonID, label: "Alex", senderName: ownerSenderName,
                                   createdAt: made.addingTimeInterval(60)))
        context.insert(ShareRule(personID: samPersonID, targetKindRaw: ShareTarget.Kind.tag.rawValue,
                                 targetID: Seeds.ID.tagWork, tagNameKey: Folder.nameKey("💼 Work"),
                                 levelRaw: ShareLevel.transcript.rawValue, createdAt: made))
        context.insert(ShareRule(personID: samPersonID, targetKindRaw: ShareTarget.Kind.recording.rawValue,
                                 targetID: Seeds.ID.recordingA, tagNameKey: nil,
                                 levelRaw: ShareLevel.audio.rawValue, createdAt: made.addingTimeInterval(1)))
        context.insert(ShareRule(personID: alexPersonID, targetKindRaw: ShareTarget.Kind.recording.rawValue,
                                 targetID: Seeds.ID.recordingB, tagNameKey: nil,
                                 levelRaw: ShareLevel.summary.rawValue, createdAt: made.addingTimeInterval(61)))
    }

    /// The title of the summary Sam made of B (`recipientBoth`), after this account made its own.
    static let samSummaryOfBTitle = "Sam's notes on the budget"
    /// The title of this account's own summary of Sam's B (`recipientBoth`).
    static let ownSummaryOfBTitle = "My notes on the budget"
    /// The link of Sam's audio share of D (`recipient`), which D's `xa.` pointer carries.
    static var samAudioLink: URL { URL(string: audioShareLinkPrefix + "1")! }

    /// When Sam's D was made, as the scenario shows it (older than C, so the lists keep A, B, C before it).
    static var samDCreatedAt: Date { Seeds.Dates.c.addingTimeInterval(-86_400) }

    /// What Sam's iPhone wrote into the zone it shares with this account: `info`, A's `xr.` at the transcript level
    /// with Sam's summary, B's at the transcript level with no summary (with `summaryOfB`, Sam's later one) and C's at
    /// the summary level (no summary yet), projected from Sam's own library (the `library` seed, with `askKaran`'s D)
    /// as the owner coordinator would; `withAudio`, also D at the audio level with its `xa.` pointer (`samAudioLink`)
    /// and its blob (the seed's audio file). `lowered`: those recordings at the summary level instead
    /// (`FakeSharingSetup.lowerOne`).
    @MainActor fileprivate static func samRecords(clock: AppClock, withAudio: Bool, summaryOfB: Bool,
                                                  lowered: Set<UUID> = []) -> SenderRecords {
        var shares: [(UUID, ShareLevel)] = [(Seeds.ID.recordingA, .transcript), (Seeds.ID.recordingB, .transcript),
                                            (Seeds.ID.recordingC, .summary)]
        shares = shares.map { lowered.contains($0.0) ? ($0.0, .summary) : $0 }
        if withAudio { shares.append((Seeds.ID.recordingD, .audio)) }
        var summaries: [UUID: (String, String)] = [
            Seeds.ID.recordingA: (samSummaryTitle, "Sam and Karan planned the site visit for next week."),
        ]
        if summaryOfB { summaries[Seeds.ID.recordingB] = (samSummaryOfBTitle, "Sam's overview of the budget talk.") }
        return senderRecords(senderName: "Sam", personID: recipientPersonID, device: "sam-iphone", clock: clock,
                             seed: withAudio ? .askKaran : .library, shares: shares, summaries: summaries, titles: [:],
                             createdAt: withAudio ? [Seeds.ID.recordingD: samDCreatedAt] : [:],
                             audioOf: withAudio ? (Seeds.ID.recordingD, samAudioLink) : nil)
    }

    /// `recipientBoth`: this account's own summary of Sam's B, made before Sam's (it stays first; Liam, 2026-12-03).
    @MainActor private static func insertOwnSummaryOfB(_ context: ModelContext, now: Date) throws {
        let ownerKey = SharedZoneID.ownerKey(ownerName: samAccount)
        let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.iphone, provider: "apple",
                                             model: "apple.core3", inputs: "fake", promptVersion: 1,
                                             madeAt: now, how: .asked)
        let summary = RecordingSummary.ready(title: ownSummaryOfBTitle, overview: "My own overview of the budget talk.",
                                             keyPoints: ["Costs went up."], actionItems: [], method: .structured, by: by)
        context.insert(ReceivedSummary(id: ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: Seeds.ID.recordingB),
                                       ownerKey: ownerKey, recordingID: Seeds.ID.recordingB,
                                       summaryData: try summary.encode(), madeAt: now))
        try context.save()
    }

    /// What Priya's iPhone wrote into the zone she shares with this account: `info` and one recording (her C, titled
    /// "Budget review") at the transcript level, no summary.
    @MainActor private static func priyaRecords(clock: AppClock) -> SenderRecords {
        senderRecords(senderName: "Priya", personID: priyaRecipientPersonID, device: "priya-iphone", clock: clock,
                      seed: .library, shares: [(Seeds.ID.recordingC, .transcript)], summaries: [:],
                      titles: [Seeds.ID.recordingC: priyaRecordingTitle], createdAt: [:], audioOf: nil)
    }

    /// A sender's zone records, and the blob in their `Audio` zone the zone's `xa.` points to.
    struct SenderRecords {
        var records: [FakeZoneRecord] = []
        var audio: StoredAudio?
    }

    /// One record as a share zone stores it.
    struct FakeZoneRecord {
        let name: String
        let type: String
        let fields: [String: ShareValue]

        init(_ record: ShareCopyRecord, fields: [String: ShareValue]? = nil) {
            name = record.name.name; type = record.type.rawValue; self.fields = fields ?? record.fields
        }
    }

    /// A sender's zone for this account, projected by `ShareProjector` from a seed of their own, with the given
    /// rules, typed titles, dates and summaries (title, overview); `audioOf` adds that recording's `xa.` pointer with
    /// the given link, and its blob: the seed's audio file (the WAV as it is, labelled `pcm-s16le/16000/1`, as the
    /// bytes are), as the owner's one copy in their `Audio` zone. `then` adds to the sender's library after the seed
    /// (`canvasSharing` builds Sam's recording there on the `empty` seed).
    @MainActor static func senderRecords(senderName: String, personID: UUID, device: String, clock: AppClock,
                                         seed: SeedName, shares: [(UUID, ShareLevel)],
                                         summaries: [UUID: (String, String)], titles: [UUID: String],
                                         createdAt: [UUID: Date], audioOf: (UUID, URL)?,
                                         then: (@MainActor (ModelContext, AppPaths) throws -> Void)? = nil) -> SenderRecords {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcribe-fake-\(device)-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let container = try ModelContainerFactory.make(inMemory: true, url: nil)
            let paths = AppPaths(root: root)
            try paths.prepare()
            try Seeds.apply(seed, context: container.mainContext, paths: paths, clock: clock)
            try then?(container.mainContext, paths)
            let store = LibraryStore(context: container.mainContext, paths: paths,
                                     deviceIdentity: FixedDeviceIdentity(device), clock: clock,
                                     localChannel: CaptureChannel.iphone)
            container.mainContext.insert(SharePerson(id: personID, label: "Liam", senderName: senderName,
                                                     createdAt: clock.now))
            let recordings = try container.mainContext.fetch(FetchDescriptor<Recording>())
            for r in recordings {
                if let title = titles[r.id] { r.title = title }
                if let date = createdAt[r.id] { r.createdAt = date }
            }
            try container.mainContext.save()
            for (id, level) in shares { try store.setShare(personID: personID, target: .recording(id), level: level) }
            for (id, made) in summaries {
                guard let r = recordings.first(where: { $0.id == id }) else { continue }
                let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.iphone, provider: "apple",
                                                     model: "apple.core3", inputs: SummaryInputs.make(r).hash,
                                                     promptVersion: 1, madeAt: clock.now, how: .auto)
                let summary = RecordingSummary.ready(
                    title: made.0, overview: made.1,
                    keyPoints: ["The visit is on Tuesday."], actionItems: [], method: .structured, by: by)
                r.storeSummaryData(try summary.encode())
            }
            try container.mainContext.save()
            let input = try store.shareProjectionInput()
            guard let zone = ShareProjector.project(input, installID: device, salt: "fake")?
                .first(where: { $0.personID == personID }) else { return SenderRecords() }
            var out = [FakeZoneRecord(zone.info)]
                + zone.recordings.values.sorted { $0.name.name < $1.name.name }.map { FakeZoneRecord($0) }
            var audio: StoredAudio?
            if let (id, link) = audioOf, let r = recordings.first(where: { $0.id == id }) {
                // The seed's file is gone once this returns: read now.
                let data = try Data(contentsOf: paths.audioURL(fileName: r.audioFileName))
                let descriptor = AudioDescriptor(recordingID: id, format: .pcm16kMono, bytes: Int64(data.count),
                                                 sha256: FakeShareTransport.sha256(data), duration: r.duration)
                out.append(FakeZoneRecord(ShareProjector.audioPointer(recordingID: id, url: link, descriptor: descriptor,
                                                                      writer: zone.info.writer)))
                audio = StoredAudio(descriptor: descriptor, data: data, created: clock.now)
            }
            return SenderRecords(records: out, audio: audio)
        } catch {
            assertionFailure("Building \(senderName)'s shared records failed: \(error)")
            return SenderRecords()
        }
    }
}
