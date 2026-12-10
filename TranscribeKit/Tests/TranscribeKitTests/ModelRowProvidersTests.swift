import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// One provider per row (`model-providers.md`, blueprint §5): this device's rows from Apple's provider and the local
/// source, the provider of each row, and the scripted local source and app opener.
@Suite("Model rows: providers")
@MainActor
struct ModelRowProvidersTests {
    static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    static let gemma = ModelKey.local(.ollama, "gemma3:12b")
    static let lms = ModelKey.local(.lmstudio, "qwen/qwen3-8b")

    static func source() -> FakeLocalModelSource {
        FakeLocalModelSource(rows: [
            LocalRow(key: qwen, status: .ready, displayName: "qwen3:14b", contextSize: 8192, supportsTools: true),
            LocalRow(key: lms, status: .notLoaded, displayName: "qwen/qwen3-8b"),
        ])
    }

    // MARK: Apple's row

    nonisolated static let appleMapping: [(LanguageAvailability, RowStatus?)] = [
        (.available, .ready),
        (.unavailable(.unsupportedLanguage), .ready),
        (.unavailable(.appleIntelligenceOff), .aiOff),
        (.unavailable(.modelNotReady), .preparing),
        (.unavailable(.notSetUp), .unavailable),
        (.unavailable(.deviceNotEligible), nil),
    ]

    @Test(arguments: appleMapping)
    func applesRowFollowsItsAvailability(_ availability: LanguageAvailability, _ status: RowStatus?) {
        #expect(LanguageProviders.appleStatus(availability) == status)
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(availability: availability), platform: .mac)
        #expect(providers.ownRows().first?.status == status)
        #expect(providers.ownRows().count == (status == nil ? 0 : 1))
    }

    @Test func theFakeGivesTheAppleKeyWithItsOwnIdentity() {
        let fake = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let providers = LanguageProviders(onDevice: fake, platform: .iPhone)
        let rows = providers.ownRows()
        #expect(rows == [ModelReporter.OwnRow(key: .apple, status: .ready, provider: "fake", model: "fake.8192")])
        #expect(providers.provider(for: .apple) === fake)
        // The model id is read from a generator once per availability, not at every read.
        _ = providers.ownRows()
        _ = providers.ownRows()
        #expect(fake.generatorCalls == 1)
        // Unavailable: the row keeps the model id it last read, without a generator.
        fake.setAvailability(.unavailable(.modelNotReady))
        #expect(providers.ownRows() == [ModelReporter.OwnRow(key: .apple, status: .preparing, provider: "fake",
                                                             model: "fake.8192")])
        #expect(fake.generatorCalls == 1)
    }

    // MARK: Local rows

    @Test func localRowsFollowApplesInTheSourcesOrder() {
        let source = Self.source()
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
        let rows = providers.ownRows()
        #expect(rows.map(\.key) == [.apple, Self.qwen, Self.lms])
        #expect(rows[1] == ModelReporter.OwnRow(key: Self.qwen, status: .ready, provider: "localServer",
                                                model: "qwen3:14b", contextSize: 8192, supportsTools: true))
        #expect(rows[2].status == .notLoaded && rows[2].model == "qwen/qwen3-8b")
        #expect(providers.provider(for: Self.qwen) === source.fakeProvider(for: Self.qwen))
        #expect(providers.provider(for: Self.gemma) == nil)
        #expect(providers.provider(for: .hosted(company: "anthropic", model: "claude")) == nil)
        #expect(providers.provider(for: ModelKey("cloud|future|x")) == nil)
    }

    @Test func noLocalRowsOffTheMac() {
        for platform in [DevicePlatform.iPhone, .iPad] {
            let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: Self.source(), platform: platform)
            #expect(providers.local == nil, "\(platform)")
            #expect(providers.ownRows().map(\.key) == [.apple], "\(platform)")
            #expect(providers.provider(for: Self.qwen) == nil, "\(platform)")
        }
    }

    @Test func aSourceChangeTellsTheObservers() {
        let source = Self.source()
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
        var told = 0
        providers.addAvailabilityObserver { told += 1 }
        let before = providers.availabilityRevision
        source.setStatus(.notRunning, of: Self.qwen)
        #expect(told == 1 && providers.availabilityRevision == before + 1)
        #expect(providers.ownRows()[1].status == .notRunning)
        #expect(providers.provider(for: Self.qwen)?.availability() == .unavailable(.serverNotRunning))
    }

    // MARK: The fakes

    @Test func theFakeSourceFollowsItsRows() {
        let source = Self.source()
        var changes = 0
        source.setOnChange { changes += 1 }
        #expect(source.fakeProvider(for: Self.qwen)?.availability() == .available)
        // A model LM Studio has not loaded has its own reason (D21), apart from Apple's "getting ready".
        #expect(source.fakeProvider(for: Self.lms)?.availability() == .unavailable(.notLoaded))
        #expect(FakeLocalModelSource.availability(for: .preparing) == .unavailable(.modelNotReady))
        #expect(source.fakeProvider(for: Self.qwen)?.kind == .localServer)
        #expect((try? source.fakeProvider(for: Self.qwen)?.generator())?.info.modelID == "qwen3:14b")
        #expect(source.serverKind(of: Self.lms) == .lmstudio && source.serverKind(of: Self.gemma) == nil)
        source.setOffered([.local(.mlx, "mlx-community/Qwen3-8B-4bit")])
        #expect(source.serverKind(of: .local(.mlx, "mlx-community/Qwen3-8B-4bit")) == .mlx)
        let kept = source.fakeProvider(for: Self.qwen)
        source.setRows([LocalRow(key: Self.qwen, status: .notRunning, displayName: "qwen3:14b")])
        #expect(source.fakeProvider(for: Self.qwen) === kept && kept?.availability() == .unavailable(.serverNotRunning))
        #expect(source.provider(for: Self.lms) == nil)
        source.lookNow(.ollama)
        #expect(source.looks == [.ollama] && changes == 2)
    }

    @Test func theFakeOpenerOpensNothing() {
        let opener = FakeServerAppOpener(installed: [.ollama])
        #expect(opener.isInstalled(.ollama) && !opener.isInstalled(.lmstudio) && !opener.isRunning(.ollama))
        opener.open(.ollama)
        #expect(opener.opened == [.ollama] && !opener.isRunning(.ollama))
        opener.setRunning([.ollama])
        #expect(opener.isRunning(.ollama))
    }

    /// The app environment hands its local source to the providers (the summary jobs' test app uses the fake).
    @Test func theAppsProvidersGetTheLocalSource() throws {
        let source = Self.source()
        let s = try SummaryApp(localModelSource: source)
        defer { s.cleanUp() }
        #expect(s.app.providers?.local === source)
        #expect(s.app.providers?.ownRows().map(\.key) == [.apple, Self.qwen, Self.lms])
    }
}

extension SyncSuites {
    /// The model list as this device reads and edits it (`ModelRanking`, blueprint §4): live statuses, the first ready
    /// row, edits written at once and only when they may be (D3a), labels (D19) and the rows whose app may be opened.
    @Suite("Model ranking")
    @MainActor
    struct ModelRankingTests {
        static let account = String(repeating: "b2", count: 32)
        static let phone = UUID(uuidString: "E0000000-0000-4000-8000-0000000000F1")!
        static let qwen = ModelRowProvidersTests.qwen
        static let gemma = ModelRowProvidersTests.gemma

        @MainActor struct Rig {
            let d: FakeDevice
            let beat: DeviceHeartbeat
            let source: FakeLocalModelSource
            let ranking: ModelRanking
            var selfID: UUID { d.store.deviceRecordID! }
            func ref(_ key: ModelKey) -> RowRef { RowRef(device: selfID, key: key) }
            var order: [RowRef] { ranking.effective.rows.map(\.ref) }
            var stored: SharedChoices? { ModelRowCodec.decodeChoices(try? d.store.deviceRow(selfID)?.choicesData) }
            var storedAccount: String?? { (try? d.store.deviceRow(selfID)).map { $0?.choicesAccount } }
        }

        func rig(sync: (@MainActor () -> HeartbeatSyncState)? = nil) throws -> Rig {
            let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
            let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
            beat.sync = sync
            let source = FakeLocalModelSource(rows: [
                LocalRow(key: Self.qwen, status: .ready, displayName: "qwen3:14b"),
                LocalRow(key: Self.gemma, status: .notRunning, displayName: "gemma3:12b"),
            ])
            let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
            let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                       clock: d.clock.appClock)
            return Rig(d: d, beat: beat, source: source, ranking: ranking)
        }

        @Test func theListHoldsTheLiveRowsAndTheFirstReadyOne() throws {
            let r = try rig()
            defer { r.d.cleanup() }
            // No list yet: D5's order (all first reported now, so in the order reported: Apple's, then the source's
            // rows in the order they were found).
            #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma)])
            #expect(r.ranking.firstReadyOwn() == r.ref(.apple))
            #expect(r.ranking.ownReady == [r.ref(.apple), r.ref(Self.qwen)])
            #expect(r.ranking.ownIdentity()[r.ref(Self.qwen)] == ModelChooser.Identity(provider: "localServer",
                                                                                      model: "qwen3:14b"))
            // A status change in the source shows at once.
            r.source.setStatus(.ready, of: Self.gemma)
            #expect(r.ranking.effective.rows.first { $0.ref.key == Self.gemma }?.status == .ready)
            let chat = try #require(r.ranking.chatProvider())
            #expect(chat.0 == r.ref(.apple) && chat.1 === r.ranking.providers.onDevice)
        }

        @Test func anEditIsWrittenAtOnceAndReordersTheList() throws {
            let r = try rig()
            defer { r.d.cleanup() }
            #expect(r.ranking.canEdit)
            #expect(r.ranking.moveToTop(r.ref(Self.qwen)) == .saved)
            #expect(r.order == [r.ref(Self.qwen), r.ref(.apple), r.ref(Self.gemma)])
            #expect(r.ranking.firstReadyOwn() == r.ref(Self.qwen))
            #expect(r.stored?.list?.rows == r.order.map(\.string) && r.stored?.list?.rev == 1)
            // With sync off the copy belongs to no account (D29).
            #expect(r.storedAccount == .some(nil))

            // Remove hides the row everywhere and bumps the marks; Add brings it back at the bottom.
            let marks = r.ranking.marksRevision
            #expect(r.ranking.remove(r.ref(Self.qwen)) == .saved)
            #expect(r.order == [r.ref(.apple), r.ref(Self.gemma)] && r.ranking.marksRevision == marks + 1)
            #expect(r.stored?.marks[r.ref(Self.qwen).string]?.gone == true)
            // The source still reports it: it stays hidden (detection never brings it back, D6).
            r.source.setStatus(.ready, of: Self.qwen)
            #expect(!r.order.contains(r.ref(Self.qwen)))
            #expect(r.ranking.add(r.ref(Self.qwen)) == .saved)
            #expect(r.order == [r.ref(.apple), r.ref(Self.gemma), r.ref(Self.qwen)])
            #expect(r.ranking.listStamp?.rev == 3)

            #expect(r.ranking.setWait(15) == .saved && r.ranking.waitMinutes == 15)
            #expect(r.ranking.setPrompt("Lead with the decisions.") == .saved)
            #expect(r.ranking.promptText == "Lead with the decisions.")
            #expect(r.ranking.resetPrompt() == .saved && r.ranking.promptText == nil)
        }

        @Test func editsWaitForTheAccountsList() throws {
            let state = DeviceHeartbeatReportTests.Box(HeartbeatSyncState(syncOn: true, account: Self.account,
                                                                          listReady: false))
            let r = try rig { state.value }
            defer { r.d.cleanup() }
            #expect(!r.ranking.canEdit)
            #expect(r.ranking.moveToTop(r.ref(Self.qwen)) == .notNow)
            #expect(r.stored == nil)
            // Known, but no account yet (just after a fresh join): still not.
            state.value = HeartbeatSyncState(syncOn: true, account: nil, listReady: true)
            #expect(!r.ranking.canEdit)
            state.value = HeartbeatSyncState(syncOn: true, account: Self.account, listReady: true)
            #expect(r.ranking.moveToTop(r.ref(Self.qwen)) == .saved)
            #expect(r.storedAccount == .some(Self.account))
            #expect(r.order.first == r.ref(Self.qwen))
        }

        @Test func theLiveReportKeepsFirstReportedAndReadySince() {
            let now = Date(timeIntervalSince1970: 2_000_000)
            let stored = DeviceReport(auto: true, away: true, name: "MacBook Pro", rows: [
                .init(k: "apple", s: "r", f: 100, rs: 150),
                .init(k: Self.qwen.raw, s: "n", f: 120),
            ])
            let live = [ModelReporter.OwnRow(key: .apple, status: .ready, provider: "apple", model: "apple.core3"),
                        ModelReporter.OwnRow(key: Self.qwen, status: .ready, provider: "localServer", model: "qwen3:14b"),
                        ModelReporter.OwnRow(key: Self.gemma, status: .notRunning)]
            var stamps = ModelRanking.OwnStamps()
            let report = ModelRanking.liveReport(live, stored: stored, auto: false, now: now, stamps: &stamps)
            #expect(report.rows.map(\.f) == [100, 120, 2_000_000])
            #expect(report.rows.map(\.rs) == [150, 2_000_000, nil])
            #expect(report.auto == false && report.away && report.name == "MacBook Pro")
            // Built again later with nothing new: the same report (the times it stamped are kept, never the clock's).
            let later = ModelRanking.liveReport(live, stored: stored, auto: false, now: now.addingTimeInterval(90),
                                                stamps: &stamps)
            #expect(later == report)
            // A row that leaves ready loses its ready-since; turning ready again starts it anew.
            var notReady = live
            notReady[1].status = .notRunning
            _ = ModelRanking.liveReport(notReady, stored: stored, auto: false, now: now.addingTimeInterval(100),
                                        stamps: &stamps)
            let again = ModelRanking.liveReport(live, stored: stored, auto: false, now: now.addingTimeInterval(200),
                                                stamps: &stamps)
            #expect(again.rows.map(\.rs) == [150, 2_000_200, nil])
        }

        @Test func labelsNameTheDevices() {
            let mac = UUID(), other = UUID(), phone1 = UUID(), phone2 = UUID(), named = UUID()
            let t = Date(timeIntervalSince1970: 1_000)
            func device(_ id: UUID, _ platform: DevicePlatform, _ created: Double, name: String? = nil) -> DeviceSnapshot {
                DeviceSnapshot(id: id, platform: platform, createdAt: t.addingTimeInterval(created), activeAt: t,
                               report: DeviceReport(auto: true, name: name, rows: []))
            }
            let labels = ModelRanking.labels(devices: [device(mac, .mac, 0), device(phone2, .iPhone, 20),
                                                       device(phone1, .iPhone, 10), device(other, .mac, 5),
                                                       device(named, .mac, 1, name: "Mac mini")],
                                             selfID: mac, selfPlatform: .mac)
            #expect(labels == [mac: "this Mac", phone1: "your iPhone", phone2: "your iPhone (2)",
                               other: "your other Mac", named: "Mac mini"])
            let fromPhone = ModelRanking.labels(devices: [device(phone1, .iPhone, 0), device(other, .mac, 5)],
                                                selfID: phone1, selfPlatform: .iPhone)
            #expect(fromPhone == [phone1: "this iPhone", other: "your Mac"])
        }

        @Test func openableRowsNeedAnInstalledAppThatIsNotRunning() throws {
            let r = try rig()
            defer { r.d.cleanup() }
            let opener = FakeServerAppOpener(installed: [.ollama])
            #expect(r.ranking.openable(with: opener) == [r.ref(Self.gemma)])
            opener.setRunning([.ollama])
            #expect(r.ranking.openable(with: opener).isEmpty)
            #expect(r.ranking.openable(with: nil).isEmpty)
            opener.setRunning([])
            opener.setInstalled([])
            #expect(r.ranking.openable(with: opener).isEmpty)
        }
    }
}
