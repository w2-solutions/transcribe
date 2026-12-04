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
    /// caches: after the first pass Sam's B is sent; Alex has not accepted; C is shared with nobody. A pass that wrote
    /// copies bumps `revision`, so those views redraw; a quiet one does not.
    @Test func theSheetReadsEachCopysState() async throws {
        let run = try launch(.owner)
        defer { run.cleanup() }
        let owner = try #require(run.app.sync?.sharing)
        let sam = FakeCloud.samPersonID, alex = FakeCloud.alexPersonID
        let before = owner.revision
        let sync = try #require(run.app.sync)
        await sync.enable()
        await owner.drain()
        #expect(owner.revision > before)
        #expect(owner.copyState(recordingID: ID.recordingB, personID: sam, level: .transcript) == .sent)
        #expect(owner.copyState(recordingID: ID.recordingB, personID: alex, level: .summary) == .awaitingAccept)
        #expect(owner.copyState(recordingID: ID.recordingC, personID: sam, level: nil) == nil)
        let index = try #require(owner.index())
        #expect(index.sharedNames(recordingID: ID.recordingB) == ["Sam", "Alex"])
        #expect(index.sharedNames(recordingID: ID.recordingC).isEmpty)
        // Once the passes have nothing left to send (A's audio may go in a later pass), a quiet pass leaves
        // `revision` alone: a pass that bumped it every time would never settle here.
        var settled = owner.revision, quiet = false
        for _ in 0..<4 {
            owner.pump()
            await owner.drain()
            if owner.revision == settled { quiet = true; break }
            settled = owner.revision
        }
        #expect(quiet, "a pass with nothing to write does not redraw the views")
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

    @Test func recipientHasSamsCopyWithSamsSummary() async throws {
        let run = try launch(.recipient, seed: .empty)
        defer { run.cleanup() }
        #expect(!run.setup.sync.startsOn && !run.app.settings.syncEnabled)
        let shared = try #require(run.app.sharedWithMe)
        shared.retryDelays = [.seconds(3600)]
        await shared.fetchNow()
        await shared.drain()
        #expect(shared.hasSenders)
        #expect(shared.senders().map(\.senderName) == ["Sam"])
        let copy = try #require(shared.copies().first)
        #expect(shared.copies().count == 1 && copy.recordingID == ID.recordingA && copy.level == .transcript)
        #expect(copy.transcriptData != nil && copy.audioInCloud == false)
        let summary = ShareCopyContent.readSentSummary(copy.summaryData)
        #expect(summary.autoTitle == FakeCloud.samSummaryTitle)
        let sections = SharedListModel.items(shared.copies().map(SharedListModel.Copy.init),
                                             senders: shared.senders().map(SharedSenderItem.init))
        #expect(sections.map(\.name) == ["Sam"] && sections[0].items.first?.preview.hasPrefix("Sam and Karan") == true)
        #expect(try run.app.container.mainContext.fetchCount(FetchDescriptor<Recording>()) == 0, "never in the library")

        // `TRANSCRIBE_SHARING_WITHDRAW`: Sam stops sharing, and the next fetch removes the copy with a notice.
        await run.setup.withdraw()
        await shared.fetchNow()
        await shared.drain()
        #expect(shared.copies().isEmpty && !shared.hasSenders)
        #expect(shared.recentRemoval?.wholeSender == true)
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
