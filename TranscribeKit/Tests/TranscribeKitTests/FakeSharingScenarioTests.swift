import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The fake sharing scenarios the UI tests run (`TRANSCRIBE_SHARING`, `sharing-ui.md` "Scenarios"), each in an
/// `AppEnvironment` wired as `Composition` wires a UI-test run: the scenario's sync transport, audio over the same fake
/// cloud, and its share transport. What the screens read is checked: the people's statuses, the copies the owner's
/// first pass writes, the quota pause, the paused owner with sync off, and the recipient's sender and copy.
@Suite("Sharing UI: fake scenarios")
@MainActor
struct FakeSharingScenarioTests {
    typealias ID = Seeds.ID

    struct Run {
        let app: AppEnvironment
        let setup: FakeSharingSetup
        let root: URL
        let suite: String
        @MainActor func cleanup() {
            app.sharedWithMe?.stop()
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
    }

    func launch(_ scenario: FakeSharingScenario, seed: SeedName = .library) throws -> Run {
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting],
                                  environment: [LaunchConfig.envSharing: scenario.rawValue])
        #expect(config.sharing == scenario)
        let clock = AppClock.frozen(Seeds.Dates.d)
        let setup = FakeCloud.sharingScenario(scenario, clock: clock)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sharing-scenario-\(UUID().uuidString)",
                                                                                 isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "sharing-scenario-\(UUID().uuidString)"
        let audio = AudioSyncDependencies(transfer: setup.sync.audioTransfer, encoder: CopyAudioEncoder(),
                                          conditions: FakeDeviceConditions(), platform: .iPhone)
        let app = try AppEnvironment(config: config,
                                     engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("test-device"),
                                     seeder: nil, syncTransport: setup.sync.transport, audio: audio,
                                     paths: AppPaths(root: root), defaults: UserDefaults(suiteName: suite)!, clock: clock,
                                     shareTransport: setup.shareTransport)
        try setup.sync.prepare(app.container.mainContext, now: clock.now)
        try Seeds.apply(seed, context: app.container.mainContext, paths: app.paths, clock: clock)
        if let store = app.sharingStore { try setup.prepare(sharingStore: store) }
        return Run(app: app, setup: setup, root: root, suite: suite)
    }

    /// Sync on as the UI-test run starts it, then the owner's first pass.
    func startOwner(_ run: Run) async throws -> ShareOwnerCoordinator {
        let sync = try #require(run.app.sync)
        let owner = try #require(sync.sharing)
        await sync.enable()
        await owner.drain()
        return owner
    }

    @Test func ownerHasSamAcceptedAndAlexInvitedAndTheFirstPassWritesTheirCopies() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        #expect(run.setup.sync.startsOn)
        let owner = try await startOwner(run)
        #expect(owner.personStatus(personID: FakeCloud.samPersonID) == .accepted)
        #expect(owner.personStatus(personID: FakeCloud.alexPersonID) == .invited)
        // Counted by itself (init and the settled rounds), never by hand: the privacy wording reads it.
        #expect(owner.peopleSharedWithCount == 2 && owner.sharesAudio, "Sam gets A at the audio level")
        let cloud = run.setup.desk.cloud, me = FakeCloud.uiTestAccount
        let sam = try #require(await cloud.shareRecords(owner: me, zoneName: ShareZoneName.zoneName(personID: FakeCloud.samPersonID)))
        #expect(sam["xr.\(ID.recordingA.uuidString)"]?.fields[ShareKey.level] == .string("audio"))
        #expect(sam["xr.\(ID.recordingB.uuidString)"]?.fields[ShareKey.level] == .string("transcript"), "B through 💼 Work")
        #expect(sam["info"]?.fields[ShareKey.senderName] == .string(FakeCloud.ownerSenderName))
        let alex = try #require(await cloud.shareRecords(owner: me, zoneName: ShareZoneName.zoneName(personID: FakeCloud.alexPersonID)))
        #expect(alex["xr.\(ID.recordingB.uuidString)"]?.fields[ShareKey.level] == .string("summary"))
        #expect(alex["xr.\(ID.recordingA.uuidString)"] == nil)
        // The person rows read the index.
        let index = try #require(owner.index())
        #expect(index.personSummaries().map(\.label) == ["Sam", "Alex"])
        #expect(index.personSummaries()[0].recordingCount == 2 && index.personSummaries()[0].tagNames == ["💼 Work"])
    }

    /// The share sheet's status lines and the transcript's sharing line (M23) read each copy's state from the zone
    /// caches: after the first passes Sam's A (audio level: its `xa.` too) and B are sent; Alex has not accepted; C is
    /// shared with nobody. A copy shared later reads "Sending" until a pass writes it; that pass bumps `revision`
    /// (measured after the participants were read, so nothing else bumps it), so those views redraw; a quiet one does
    /// not.
    @Test func theSheetReadsEachCopysState() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        run.app.settings.syncAudio = false
        let owner = try await startOwner(run)
        let sam = FakeCloud.samPersonID, alex = FakeCloud.alexPersonID
        // A pass: shared audio never goes beside an audio sync transfer, so the library's audio sync ends first.
        func pass() async {
            await run.app.sync?.audio?.drain()
            owner.pump()
            await owner.drain()
        }
        // Once the passes have nothing left to send (A's audio may go in a later pass), a quiet pass leaves
        // `revision` alone: a pass that bumped it every time would never settle here.
        var settled = owner.revision, quiet = false
        for _ in 0..<4 {
            let passes = owner.passCount
            await pass()
            #expect(owner.passCount > passes, "a pass ran")
            if owner.revision == settled { quiet = true; break }
            settled = owner.revision
        }
        #expect(quiet, "a pass with nothing to write does not redraw the views")
        #expect(owner.copyState(recordingID: ID.recordingA, personID: sam, level: .audio) == .sent, "A and its audio")
        #expect(owner.copyState(recordingID: ID.recordingB, personID: sam, level: .transcript) == .sent)
        #expect(owner.copyState(recordingID: ID.recordingB, personID: alex, level: .summary) == .awaitingAccept)
        #expect(owner.copyState(recordingID: ID.recordingC, personID: sam, level: nil) == nil)
        let index = try #require(owner.index())
        #expect(index.sharedNames(recordingID: ID.recordingB) == ["Sam", "Alex"])
        #expect(index.sharedNames(recordingID: ID.recordingC).isEmpty)

        // C shared with Sam at the audio level while its audio is not in iCloud yet and audio sync waits (a recording
        // runs; Sync audio is off here, so only what sharing asks for uploads): no `xr.` in the zone yet, so
        // "Sending"; the pass writes the copy but not its pointer ("Audio waits"), and redraws the views; once audio
        // sync put C's audio in the `Audio` zone, the pass adds Sam to its audio share and writes the pointer: "Sent".
        let audio = try #require(run.app.sync?.audio)
        audio.isBusy = { true }
        try owner.setShare(personID: sam, target: .recording(ID.recordingC), level: .audio)
        #expect(owner.copyState(recordingID: ID.recordingC, personID: sam, level: .audio) == .sending)
        let r = owner.revision, passes = owner.passCount
        await pass()
        #expect(owner.passCount > passes, "a pass ran")
        #expect(owner.copyState(recordingID: ID.recordingC, personID: sam, level: .audio) == .audioWaiting)
        #expect(owner.revision > r, "the pass that wrote C's copy redraws the sheet and the sharing line")
        audio.isBusy = { false }
        let r2 = owner.revision
        await pass()
        #expect(owner.copyState(recordingID: ID.recordingC, personID: sam, level: .audio) == .sent)
        #expect(owner.revision > r2, "the pass that sent C's audio redraws them too")
    }

    /// Remove iCloud Copy names only the people it takes something from (M23 review): Sam (accepted) and Alex
    /// (invited) have zones; Priya, added with a rule but never invited, has nothing in iCloud. With sync off it is
    /// the same (the dialog is offered then).
    @Test func removeICloudCopyCountsOnlyThePeopleInvited() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        let owner = try await startOwner(run)
        #expect(owner.peopleWithCopiesCount() == 2)
        let priya = try owner.createPerson(label: "Priya", senderName: "Liam")
        try owner.setShare(personID: priya, target: .recording(ID.recordingC), level: .transcript)
        #expect(owner.peopleSharedWithCount == 3, "the privacy count counts every rule")
        #expect(owner.peopleWithCopiesCount() == 2, "Priya was never invited")
        try await #require(run.app.sync).disable(removeCloudCopy: false)
        #expect(owner.personStatus(personID: FakeCloud.samPersonID) == .paused)
        #expect(owner.peopleWithCopiesCount() == 2)
    }

    /// The lists draw from `index()`, which reads the store only after something changed (M23 review: it ran
    /// `SharingIndex.read` on every redraw): a library save (here, from another device or window too), the owner's
    /// own changes, or unsaved changes; else it returns the last read. `freshIndex()` always reads.
    @Test func theListsReadTheIndexOnlyAfterAChange() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        let owner = try await startOwner(run)
        _ = owner.index()
        let reads = owner.indexReads
        #expect(owner.index()?.sharedNames(recordingID: ID.recordingB) == ["Sam", "Alex"])
        _ = owner.index()
        #expect(owner.indexReads == reads, "a redraw with nothing changed reads nothing")

        // A library save (B loses 💼 Work, through which Sam got it): read again.
        try run.app.store.removeTag(ID.tagWork, fromRecording: ID.recordingB)
        #expect(owner.index()?.sharedNames(recordingID: ID.recordingB) == ["Alex"])
        #expect(owner.indexReads == reads + 1)
        _ = owner.index()
        #expect(owner.indexReads == reads + 1)

        // An unsaved change is read too.
        let c = try #require(try run.app.container.mainContext.fetch(FetchDescriptor<Recording>()).first { $0.id == ID.recordingC })
        c.tagIDs = (c.tagIDs ?? []) + [ID.tagWork]
        #expect(owner.index()?.sharedNames(recordingID: ID.recordingC) == ["Sam"])
        try run.app.container.mainContext.save()

        // The owner's own change.
        try owner.setShare(personID: FakeCloud.alexPersonID, target: .recording(ID.recordingA), level: .summary)
        #expect(owner.index()?.sharedNames(recordingID: ID.recordingA) == ["Sam", "Alex"])
        let after = owner.indexReads
        _ = owner.freshIndex()
        #expect(owner.indexReads == after + 1, "the prompts' read always reads")
    }

    /// Add Person's "Your name": the `library` seed marks Liam's voice as the user, so it is not asked (the UI test
    /// asserts the field is absent); without a named voice marked as the user, or with a name over 40 characters, it
    /// is asked and required.
    @Test func yourNameIsAskedOnlyWithoutANamedVoiceMarkedAsTheUser() throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        let owner = try #require(run.app.sync?.sharing)
        #expect(owner.defaultSenderName() == "Liam")
        #expect(!ShareNameInput.asksForSenderName(defaultSender: owner.defaultSenderName()))
        #expect(ShareNameInput.addPersonProblem(name: "Priya", senderName: "", defaultSender: "Liam") == nil)
        #expect(ShareNameInput.senderName(typed: "", defaultSender: "Liam") == "Liam")

        let me = try #require(try run.app.container.mainContext.fetch(FetchDescriptor<VoiceProfile>()).first { $0.isMe })
        me.name = String(repeating: "x", count: 41)
        #expect(owner.defaultSenderName() == nil, "a name the store would refuse is no default")
        me.name = "Liam"
        me.isMe = false
        #expect(owner.defaultSenderName() == nil)
        #expect(ShareNameInput.asksForSenderName(defaultSender: nil))
        // Then "Your name" is required, with the store's own rules.
        #expect(ShareNameInput.addPersonProblem(name: "Priya", senderName: "", defaultSender: nil) == .empty)
        #expect(ShareNameInput.addPersonProblem(name: "Priya", senderName: "   ", defaultSender: nil) == .empty)
        #expect(ShareNameInput.addPersonProblem(name: "Priya", senderName: String(repeating: "y", count: 41),
                                                defaultSender: nil) == .tooLong)
        #expect(ShareNameInput.addPersonProblem(name: "", senderName: "Liam", defaultSender: nil) == .empty)
        #expect(ShareNameInput.addPersonProblem(name: "Priya", senderName: " Liam  W ", defaultSender: nil) == nil)
        #expect(ShareNameInput.problem(String(repeating: "z", count: 40)) == nil)
        #expect(ShareNameInput.problem("a  " + String(repeating: "z", count: 38)) == nil, "spaces collapse as the store's")
        // The form and the store agree: what the form lets through, the store takes.
        let id = try owner.createPerson(label: "Priya", senderName: ShareNameInput.senderName(typed: " Liam  W ", defaultSender: nil))
        #expect(owner.person(id)?.senderName == "Liam W")
    }

    /// The fake invitation sheet's desk: Send and Accept makes a person "Accepted" after the pass that follows; Send
    /// Invite alone "Invited".
    @Test func theInviteDeskInvitesAndAccepts() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        let owner = try await startOwner(run)
        let priya = try owner.createPerson(label: "Priya", senderName: "Liam")
        #expect(owner.personStatus(personID: priya) == .notInvited)
        let handle = try #require(try await owner.prepareInvite(personID: priya))
        await run.setup.desk.invite(zoneName: handle.zoneName, accept: true)
        owner.inviteFinished(personID: priya, outcome: .saved)
        await owner.drain()
        #expect(owner.personStatus(personID: priya) == .accepted)

        let jo = try owner.createPerson(label: "Jo", senderName: "Liam")
        let joHandle = try #require(try await owner.prepareInvite(personID: jo))
        await run.setup.desk.invite(zoneName: joHandle.zoneName, accept: false)
        owner.inviteFinished(personID: jo, outcome: .saved)
        await owner.drain()
        #expect(owner.personStatus(personID: jo) == .invited)
    }

    @Test func ownerSyncOffIsPaused() async throws {
        let run = try launch(.ownerSyncOff)
        defer { run.cleanup() }
        #expect(!run.setup.sync.startsOn)
        let owner = try #require(run.app.sync?.sharing)
        #expect(!run.app.settings.syncEnabled)
        #expect(owner.personStatus(personID: FakeCloud.samPersonID) == .paused)
        #expect(owner.personStatus(personID: FakeCloud.alexPersonID) == .paused)
        #expect(owner.people().count == 2)
        // Stop Sharing with sync off deletes the zone first, then the person.
        try await owner.stopSharing(personID: FakeCloud.alexPersonID)
        #expect(owner.people().map(\.label) == ["Sam"])
        let zones = await run.setup.desk.cloud.shareZoneNames(owner: FakeCloud.uiTestAccount)
        #expect(zones == [ShareZoneName.zoneName(personID: FakeCloud.samPersonID)])
    }

    @Test func ownerQuotaPausesSharing() async throws {
        let run = try launch(.ownerQuota)
        defer { run.cleanup() }
        let owner = try await startOwner(run)
        #expect(owner.isQuotaPaused)
        #expect(owner.isQuotaPaused(personID: FakeCloud.samPersonID))
    }

    @Test func recipientHasSamsCopiesAndPriyas() async throws {
        let run = try launch(.recipient, seed: .empty)
        defer { run.cleanup() }
        #expect(!run.setup.sync.startsOn && !run.app.settings.syncEnabled)
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        #expect(shared.hasSenders)
        #expect(Set(shared.senders().compactMap(\.senderName)) == ["Sam", "Priya"])
        let sam = SharedZoneID.ownerKey(ownerName: FakeCloud.samAccount)
        let samCopies = shared.copies().filter { $0.ownerKey == sam }
        #expect(samCopies.map(\.recordingID) == [ID.recordingA, ID.recordingB, ID.recordingC, ID.recordingD],
                "newest first (D is shown as older than C)")
        #expect(samCopies.map(\.level) == [.transcript, .transcript, .summary, .audio])
        let copy = try #require(samCopies.first)
        #expect(copy.transcriptData != nil && copy.audioInCloud == false)
        let summary = ShareCopyContent.readSentSummary(copy.summaryData)
        #expect(summary.autoTitle == FakeCloud.samSummaryTitle)
        #expect(samCopies[2].transcriptData == nil, "C is summary only")
        // D (M25): its audio is in iCloud and comes down by Download Now on any network.
        let d = samCopies[3]
        #expect(d.audioInCloud && d.audioBytes > 0 && d.transcriptData != nil)
        #expect(shared.audioURL(copyKey: d.key).pathExtension == "m4a")
        let sections = SharedListModel.items(shared.copies().map(SharedListModel.Copy.init),
                                             senders: shared.senders().map(SharedSenderItem.init))
        #expect(sections.map(\.name) == ["Priya", "Sam"])
        #expect(sections[0].items.map(\.title) == [FakeCloud.priyaRecordingTitle])
        #expect(sections[1].items.first?.preview.hasPrefix("Sam and Karan") == true)
        #expect(sections[1].items.map(\.preview)[2] == "Sam shared the summary only.")
        #expect(SharedListModel.entrySummary(shared.senders().map(SharedSenderItem.init)) == "From Priya and Sam")
        #expect(try run.app.container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 0, "never in the library")

        // `TRANSCRIBE_SHARING_WITHDRAW`: both stop sharing, and the next fetch removes the copies with a notice.
        await run.setup.withdraw()
        await shared.fetchNow()
        await shared.drain()
        #expect(shared.copies().isEmpty && !shared.hasSenders)
        #expect(shared.recentRemoval?.wholeSender == true)
        // Both senders went in one fetch: the views find the copy on screen among every removal (M25).
        let removals = shared.takeRemovals()
        #expect(removals.count == 2 && removals.allSatisfy(\.wholeSender))
        #expect(Set(removals.flatMap(\.keys)) == Set(samCopies.map(\.key) + sections[0].items.map(\.key)))
        #expect(shared.takeRemovals().isEmpty && shared.recentRemoval == nil, "taken once")
    }

    /// `TRANSCRIBE_SHARING_WITHDRAW_ONE` (M25 review): Sam un-shares only D, so one fetch removes that copy alone
    /// (not the whole sender), and the app's player, which had D's file loaded, lets it go (`AppEnvironment` wires
    /// the coordinator's file deletes to `PlaybackController.unload`). D's audio is declared PCM, as its bytes are.
    @Test func recipientWithdrawOneTakesOnlyDAndUnloadsThePlayer() async throws {
        let run = try launch(.recipient, seed: .empty)
        defer { run.cleanup() }
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        let d = try #require(shared.copies().first { $0.recordingID == ID.recordingD })
        #expect(d.audioFormat == AudioFormat.pcm16kMono.rawValue)
        shared.downloadNow(copyKey: d.key)
        await shared.drain()
        let url = try #require(shared.audioState(copyKey: d.key).playableURL)
        try run.app.player.load(url: url)
        #expect(run.app.player.loadedURL == url)

        await run.setup.withdrawOne()
        await shared.fetchNow()
        await shared.drain()
        let sam = SharedZoneID.ownerKey(ownerName: FakeCloud.samAccount)
        #expect(shared.copies().filter { $0.ownerKey == sam }.map(\.recordingID)
                == [ID.recordingA, ID.recordingB, ID.recordingC])
        let removals = shared.takeRemovals()
        #expect(removals.count == 1 && removals.first?.keys == [d.key] && removals.first?.wholeSender == false)
        #expect(removals.first?.ownerKey == sam && removals.first?.senderName == "Sam")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(run.app.player.loadedURL == nil && !run.app.player.isPlaying, "the player let the deleted file go")
    }

    /// `TRANSCRIBE_SHARING_LOWER_ONE` (M25 review): Sam lowers only A to the summary level, so one fetch keeps A with
    /// Sam's summary and no transcript (chat is then no longer offered on it), announces no removal, and leaves the
    /// other copies as they were.
    @Test func recipientLowerOneKeepsAAtTheSummaryLevel() async throws {
        let run = try launch(.recipient, seed: .empty)
        defer { run.cleanup() }
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        let before = try #require(shared.copies().first { $0.recordingID == ID.recordingA })
        #expect(before.level == .transcript && before.transcriptData != nil)
        let others = shared.copies().filter { $0.recordingID != ID.recordingA }.map { ($0.key, $0.level) }

        await run.setup.lowerOne(clock: AppClock.frozen(Seeds.Dates.d))
        await shared.fetchNow()
        await shared.drain()
        let a = try #require(shared.copies().first { $0.recordingID == ID.recordingA })
        #expect(a.key == before.key && a.level == .summary && a.transcriptData == nil)
        #expect(a.summaryData != nil, "Sam's summary stays")
        #expect(!SharedTranscriptModel.offersChat(level: a.level, hasTurns: false, provider: .apple))
        #expect(shared.takeRemovals().isEmpty)
        #expect(shared.copies().filter { $0.recordingID != ID.recordingA }.map { ($0.key, $0.level) }
                .elementsEqual(others) { $0 == $1 })
    }

    /// D's audio (M25): on Wi-Fi the iPhone downloads it by itself in front; on a mobile network it waits for Wi-Fi
    /// until Download Now, which takes it on any network; the player then has the file.
    @Test func recipientDownloadsDsAudioNowOnCellular() async throws {
        let run = try launch(.recipient, seed: .empty)
        defer { run.cleanup() }
        let conditions = try #require(run.app.sharedWithMe?.conditions as? FakeDeviceConditions)
        conditions.network = .metered
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        let d = try #require(shared.copies().first { $0.recordingID == ID.recordingD })
        guard case .inICloud(let bytes, .network) = shared.audioState(copyKey: d.key) else {
            Issue.record("D's audio should wait for Wi-Fi: \(shared.audioState(copyKey: d.key))")
            return
        }
        #expect(bytes == d.audioBytes)
        shared.downloadNow(copyKey: d.key)
        await shared.drain()
        #expect(shared.audioState(copyKey: d.key) == .local(shared.audioURL(copyKey: d.key)))
    }

    /// `recipientBoth` (M25): Sam's later summary of B and this account's own both show, the own one first and open.
    @Test func recipientBothShowsBothSummariesOfB() async throws {
        let run = try launch(.recipientBoth, seed: .empty)
        defer { run.cleanup() }
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        let b = try #require(shared.copies().first { $0.recordingID == ID.recordingB })
        let own = RecordingSummary.read(shared.ownSummary(of: b)?.summaryData)
        let sender = ShareCopyContent.readSentSummary(b.summaryData)
        #expect(own.autoTitle == FakeCloud.ownSummaryOfBTitle && sender.autoTitle == FakeCloud.samSummaryOfBTitle)
        let p = SharedSummaryPresentation.make(level: b.level, sender: sender, own: own, eligibility: .eligible,
                                               local: .available, providerOnDevice: true, deletePending: false,
                                               senderName: "Sam", isMaking: false)
        guard p.blocks.count == 2, case .own(let mine) = p.blocks[0], case .sender(let sams, collapsed: true) = p.blocks[1]
        else {
            Issue.record("both summaries, the own one first: \(p.blocks)")
            return
        }
        #expect(mine.title == FakeCloud.ownSummaryOfBTitle && sams.title == FakeCloud.samSummaryOfBTitle)
        #expect(p.senderTitle == "Sam's summary" && p.canSummariseAgain && !p.canSummarise)
    }

    /// `recipientInvited` (M24): no sender until the invitation (`TRANSCRIBE_SHARE_INVITE=pending`) is accepted, then
    /// Sam's three copies; the own-share and ended invitations are refused with their own errors.
    @Test func recipientInvitedAcceptsTheWaitingInvitation() async throws {
        let run = try launch(.recipientInvited, seed: .empty)
        defer { run.cleanup() }
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        #expect(shared.senders().isEmpty && shared.copies().isEmpty)
        // Both are known up front (the accept sheet then offers no Accept); the pending one is not.
        #expect(FakeCloud.fakeInvitation(.ownShare).refusal == .ownShare)
        #expect(FakeCloud.fakeInvitation(.ended).refusal == .unavailable)
        #expect(FakeCloud.fakeInvitation(.pending).refusal == nil)
        await #expect(throws: ShareAcceptError.ownShare) { try await shared.accept(FakeCloud.fakeInvitation(.ownShare)) }
        await #expect(throws: ShareAcceptError.unavailable) { try await shared.accept(FakeCloud.fakeInvitation(.ended)) }
        #expect(shared.senders().isEmpty)
        let invitation = FakeCloud.fakeInvitation(.pending)
        #expect(invitation.ownerName == "Sam")
        let accepted = try await shared.accept(invitation)
        await shared.drain()
        #expect(shared.senders().map(\.ownerKey) == [accepted.zone.ownerKey])
        #expect(shared.senders().first?.senderName == "Sam")
        #expect(shared.copies().map(\.recordingID) == [ID.recordingA, ID.recordingB, ID.recordingC])
    }

    /// A pasted link (Paste Invite Link…) reaches the same share; text that holds no link is refused.
    @Test func recipientInvitedAcceptsAPastedLink() async throws {
        let run = try launch(.recipientInvited, seed: .empty)
        defer { run.cleanup() }
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await #expect(throws: ShareAcceptError.notAShare) { try await shared.acceptLink("see you tomorrow") }
        try await shared.acceptLink("Join me: \(FakeCloud.samShareLink.absoluteString).")
        await shared.drain()
        #expect(shared.senders().first?.senderName == "Sam" && shared.copies().count == 3)
    }

    /// The hooks are read only in UI-test runs, the only runs `Composition` prepares a scenario's stores, invitation
    /// desk and withdrawal for; the real app and a plain fake-engine run ignore them (no half-working sharing).
    @Test func theHooksNeedAUITestRun() {
        let env = [LaunchConfig.envSharing: "owner", LaunchConfig.envShareInvite: "pending",
                   LaunchConfig.envSharingWithdraw: "5"]
        for args in [[], [LaunchConfig.argUseFakeEngine]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.sharing == nil && c.shareInvite == nil && c.sharingWithdraw == nil, "\(args)")
        }
        for args in [[LaunchConfig.argUITesting], [LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.sharing == .owner && c.shareInvite == .pending && c.sharingWithdraw == 5)
        }
    }
}
