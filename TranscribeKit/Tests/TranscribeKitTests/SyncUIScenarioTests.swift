import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The UI-test sync scenarios (`TRANSCRIBE_SYNC=fake:<scenario>`, §8.6), run the way the app runs them: seed, prepare
    /// the store, switch on as the scenario says, then `start()` as `onLaunch` does. The UI tests then only check what
    /// the screens show.
    @Suite("Sync: UI-test scenarios")
    @MainActor
    struct SyncUIScenarioTests {
        /// One app launch on a Mac (or, with `channel`, an iPhone) with a scenario and a seed.
        @MainActor
        final class Launch {
            let setup: FakeSyncSetup
            let container: ModelContainer
            let paths: AppPaths
            let store: LibraryStore
            let settings: AppSettings
            let sync: SyncCoordinator
            var context: ModelContext { container.mainContext }
            let account = FakeCloud.uiTestAccount

            /// `audio`: the Mac runs audio sync over the scenario's `audioTransfer`, as the app does.
            init(_ scenario: FakeSyncScenario, seed: SeedName, audio: Bool = false,
                 channel: String = CaptureChannel.mac) throws {
                let clock = AppClock.frozen(Seeds.Dates.d)
                setup = FakeCloud.scenario(scenario, clock: clock)
                container = try ModelContainerFactory.make(inMemory: true, url: nil)
                paths = AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("sync-ui-\(UUID().uuidString)"))
                try Seeds.apply(seed, context: container.mainContext, paths: paths, clock: clock)
                store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: FixedDeviceIdentity(channel),
                                     clock: clock, localChannel: channel)
                _ = try store.stampCaptureChannels()
                try setup.prepare(container.mainContext, now: clock.now)
                settings = AppSettings(defaults: UserDefaults(suiteName: "sync-ui-\(UUID().uuidString)")!)
                settings.syncEnabled = setup.startsOn
                sync = SyncCoordinator(store: store, transport: setup.transport, settings: settings, clock: clock,
                                       modelKey: EmbeddingModelID.fake.key,
                                       audio: audio ? AudioSyncDependencies(transfer: setup.audioTransfer,
                                                                            encoder: CopyAudioEncoder(),
                                                                            conditions: FakeDeviceConditions(),
                                                                            platform: channel == CaptureChannel.mac
                                                                                ? .mac : .iPhone) : nil)
                sync.audio?.prepareOnLaunch()
                sync.debounce = .seconds(3600)
            }

            func cleanup() { try? FileManager.default.removeItem(at: paths.root) }
            func count<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? -1 }
            func recordings() -> [Recording] { (try? context.fetch(FetchDescriptor<Recording>())) ?? [] }
            func cloudRecords() async -> [String: [String: SyncValue]] { await setup.transport.cloud.records(account: account) }
        }

        @Test func freshStartsOffAndJoinsWhenSwitchedOn() async throws {
            let l = try Launch(.fresh, seed: .library)
            defer { l.cleanup() }
            #expect(!l.setup.startsOn)
            await l.sync.start()
            #expect(l.sync.status == .off)
            await l.sync.enable()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            #expect(await l.cloudRecords().keys.filter { $0.hasPrefix("rec.") }.count == 3)
        }

        @Test func remoteLibraryArrivesWithoutAudio() async throws {
            let l = try Launch(.remoteLibrary, seed: .empty)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            let recordings = l.recordings()
            #expect(recordings.count == 3)
            #expect(recordings.allSatisfy { $0.captureChannel == CaptureChannel.iphone && $0.stage == .ready })
            #expect(recordings.allSatisfy { !l.store.hasLocalAudio($0) })
            #expect(l.count(VoiceProfile.self) == 2 && l.count(VoiceSample.self) == 5)
            // Karan's voice was learned on the iPhone only: a Mac recording of him can only be asked about.
            let karan = try #require((try l.context.fetch(FetchDescriptor<VoiceProfile>())).first { $0.name == "Karan" })
            #expect(NameSpeakerModel.askPrompt(suggested: karan, recordingChannel: CaptureChannel.mac, copy: DeviceCopy(platform: .mac))?
                .hasPrefix("Karan was named on your iPhone") == true)
        }

        @Test func remoteLibraryWithAudioDownloadsOnTheMac() async throws {
            let l = try Launch(.remoteLibraryWithAudio, seed: .empty, audio: true)
            defer { l.cleanup() }
            let audio = try #require(l.sync.audio)
            await l.sync.start()
            await audio.drain()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            let recordings = l.recordings()
            #expect(recordings.count == 3)
            #expect(recordings.allSatisfy { l.store.hasLocalAudio($0) })
            #expect(recordings.allSatisfy { audio.state(of: $0) == .local })
            // The same library as `remoteLibrary`, plus a marker per recording.
            let markers = await l.cloudRecords().keys.filter { $0.hasPrefix("au.") }
            #expect(markers.count == 3)
            #expect(await l.setup.audioTransfer.downloads == 3)
            #expect(await l.setup.audioTransfer.uploads == 0)
        }

        @Test func signedOutPauses() async throws {
            let l = try Launch(.signedOut, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .paused(.noAccount))
            #expect(SyncCopy.statusLine(l.sync.status, now: Seeds.Dates.d) == "Not signed in to iCloud")
        }

        @Test func accountSwitchedAsksBeforeUploading() async throws {
            let l = try Launch(.accountSwitched, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .paused(.accountChanged))
            #expect(await l.cloudRecords().isEmpty)
            await l.sync.resolveAccountChange(merge: true)
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            #expect(await l.cloudRecords().keys.filter { $0.hasPrefix("rec.") }.count == 3)
        }

        @Test func zoneRemovedPausesThenReuploads() async throws {
            let l = try Launch(.zoneRemoved, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .paused(.zoneRemoved))
            #expect(l.count(Recording.self) == 3)   // local data stays
            #expect(SyncCopy.statusLine(l.sync.status, now: Seeds.Dates.d) == SyncCopy.zoneRemoved)
            await l.sync.enable()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            #expect(await l.cloudRecords().keys.filter { $0.hasPrefix("rec.") }.count == 3)
        }

        @Test func duplicateKaranGivesABannerNotAMerge() async throws {
            let l = try Launch(.duplicateKaran, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.duplicateNames == ["Karan"])
            let karans = try l.context.fetch(FetchDescriptor<VoiceProfile>()).filter { $0.name == "Karan" }
            #expect(karans.count == 2)
            #expect(karans.contains { $0.id == FakeCloud.iPhoneKaranID })
        }

        /// `summaryWaitingForMac` with the `summaries` seed on an iPhone that cannot make summaries: the Mac's row
        /// counts from the first frame (before any fetch), the fetch changes nothing about it, and the recordings
        /// without a summary wait for it.
        @Test func summaryWaitingForMacWaitsFromTheFirstFrame() async throws {
            let l = try Launch(.summaryWaitingForMac, seed: .summaries, channel: CaptureChannel.iphone)
            defer { l.cleanup() }
            #expect(l.setup.startsOn)
            let mac = DeviceInfo(id: Seeds.ID.macDevice, platform: .mac, activeAt: Seeds.Dates.d.addingTimeInterval(-2 * 3600))
            #expect(try l.store.otherDeviceWait(syncOn: true) == .notOpen(mac, model: "Apple's model"),
                    "before the first fetch")
            let cloud = await l.cloudRecords()
            #expect(cloud.keys.sorted() == [SyncRecordID(type: .device, entityID: Seeds.ID.macDevice).recordName])
            await l.sync.start()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            #expect(try l.store.otherDeviceWait(syncOn: true) == .notOpen(mac, model: "Apple's model"), "after it")
            let row = try #require(try l.store.deviceRow(Seeds.ID.macDevice))
            #expect(row.activeAt == mac.activeAt && row.summarizerRaw == "ready")
            // This iPhone's own library went up; the Mac's record was never sent back.
            let after = await l.cloudRecords()
            #expect(after.keys.filter { $0.hasPrefix("rec.") }.count == 5)
            #expect(after[SyncRecordID(type: .device, entityID: Seeds.ID.macDevice).recordName]
                    == cloud[SyncRecordID(type: .device, entityID: Seeds.ID.macDevice).recordName])
            #expect(try l.store.recording(Seeds.ID.recordingB).storedSummary == .none)
        }

        /// `summaryFromMac` with the `empty` seed on an iPhone: B arrives with the Mac's summary and its automatic
        /// title, A and C without one while the Mac (active 5 minutes ago) is making theirs.
        @Test func summaryFromMacArrivesOnTheIPhone() async throws {
            let l = try Launch(.summaryFromMac, seed: .empty, channel: CaptureChannel.iphone)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .idle(lastSync: Seeds.Dates.d))
            #expect(l.recordings().count == 3)
            let b = try l.store.recording(Seeds.ID.recordingB)
            guard case .ready(let made) = b.storedSummary else { Issue.record("B has no summary"); return }
            #expect(made.by.device == Seeds.ID.macDevice && made.by.channel == CaptureChannel.mac)
            #expect(made.by.inputs == SummaryInputs.make(b).hash, "made from B's inputs as they are here")
            #expect(b.autoTitle == FakeCloud.macSummaryTitle && b.displayTitle == FakeCloud.macSummaryTitle)
            #expect(b.searchText.contains(FakeCloud.macSummaryTitle.lowercased()))
            for id in [Seeds.ID.recordingA, Seeds.ID.recordingC] {
                #expect(try l.store.recording(id).storedSummary == .none)
            }
            let mac = DeviceInfo(id: Seeds.ID.macDevice, platform: .mac, activeAt: Seeds.Dates.d.addingTimeInterval(-5 * 60))
            let wait = try l.store.otherDeviceWait(syncOn: true)
            #expect(wait == .elsewhere(mac, model: "Apple's model", until: mac.activeAt.addingTimeInterval(SummaryPolicy.freshFor)),
                    "\(wait)")
        }

        @Test func massDeleteHoldsTheDeletesThenRestores() async throws {
            let l = try Launch(.massDelete, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            #expect(l.sync.status == .paused(.massDelete))
            #expect(l.sync.heldDeleteCount == FakeCloud.massDeleteCount)
            #expect(await l.cloudRecords().count == FakeCloud.massDeleteCount)
            await l.sync.resolveMassDelete(confirm: false)
            #expect(!l.sync.status.isPaused)
            #expect(l.count(Recording.self) == 3 + FakeCloud.massDeleteCount)
        }

        @Test func massDeleteConfirmRemovesThemFromICloud() async throws {
            let l = try Launch(.massDelete, seed: .library)
            defer { l.cleanup() }
            await l.sync.start()
            await l.sync.resolveMassDelete(confirm: true)
            #expect(!l.sync.status.isPaused)
            let names = await l.cloudRecords().keys
            #expect(!names.contains { $0.hasPrefix("rec.C0000000") })
            #expect(names.filter { $0.hasPrefix("rec.") }.count == 3)   // this device's own library went up instead
            #expect(l.count(Recording.self) == 3)
        }
    }
}
