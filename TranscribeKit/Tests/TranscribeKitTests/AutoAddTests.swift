import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Detected models join the list by themselves (`model-providers.md` "Detection", D5, D6, D21): at the bottom, never
/// moved up, never added back after the user removed them; Add Model brings one back. Milestone 1's chosen model is
/// put at the top once, when this Mac first reports it (`pinFirstWhenFound`). Over `FakeLocalModelSource`.
@Suite("Model list: detected models are added by themselves")
@MainActor
struct AutoAddTests {
    nonisolated static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    nonisolated static let gemma = ModelKey.local(.ollama, "gemma3:12b")
    nonisolated static let lms = ModelKey.local(.lmstudio, "qwen/qwen3-8b")
    nonisolated static let mlx = ModelKey.local(.mlx, "mlx-community/Qwen3-8B-4bit")

    @MainActor struct Rig {
        let d: FakeDevice
        let source: FakeLocalModelSource
        let ranking: ModelRanking
        var selfID: UUID { d.store.deviceRecordID! }
        func ref(_ key: ModelKey) -> RowRef { RowRef(device: selfID, key: key) }
        var order: [RowRef] { ranking.effective.rows.map(\.ref) }
        func row(_ key: ModelKey, _ status: RowStatus = .ready) -> LocalRow {
            LocalRow(key: key, status: status, displayName: key.model ?? key.raw)
        }
        /// Another ranking on the same store and source, as after a relaunch.
        func relaunched() -> ModelRanking {
            let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
            let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
            return ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                clock: d.clock.appClock)
        }
    }

    func rig(rows: [LocalRow], pin: String? = nil, pinFor: TimeInterval = 30 * 24 * 3600,
             sync: (@MainActor () -> HeartbeatSyncState)? = nil) throws -> Rig {
        let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
        if let pin {
            d.settings.pinFirstWhenFound = pin
            d.settings.pinFirstUntil = d.clock.date.addingTimeInterval(pinFor)
        }
        let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
        beat.sync = sync
        let source = FakeLocalModelSource(rows: rows)
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
        let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                   clock: d.clock.appClock)
        return Rig(d: d, source: source, ranking: ranking)
    }

    // MARK: Added by themselves

    @Test func aDetectedModelAppearsAtTheBottom() throws {
        let r = try rig(rows: [LocalRow(key: Self.qwen, status: .ready, displayName: "qwen3:14b")])
        defer { r.d.cleanup() }
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen)])
        // Found later: at the bottom, with no list written yet.
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma, .notRunning)])
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma)])
        // The user orders the list; a model found after that still lands at the bottom.
        #expect(r.ranking.moveToTop(r.ref(Self.qwen)) == .saved)
        #expect(r.order == [r.ref(Self.qwen), r.ref(.apple), r.ref(Self.gemma)])
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma, .notRunning), r.row(Self.lms)])
        #expect(r.order == [r.ref(Self.qwen), r.ref(.apple), r.ref(Self.gemma), r.ref(Self.lms)])
        // Never moved up: not when it turns ready while the rows above it are not, nor after a relaunch.
        r.source.setStatus(.ready, of: Self.gemma)
        r.source.setStatus(.notRunning, of: Self.qwen)
        #expect(r.order == [r.ref(Self.qwen), r.ref(.apple), r.ref(Self.gemma), r.ref(Self.lms)])
        #expect(r.relaunched().effective.rows.map(\.ref) == r.order)
        // mlx_lm.server's models are offered, never added by themselves (D21).
        r.source.setOffered([Self.mlx])
        #expect(!r.order.contains(r.ref(Self.mlx)))
        #expect(r.source.chosenOffered.isEmpty)
    }

    /// A fake run's servers (`TRANSCRIBE_LOCAL_SERVERS`) are all found in the same second: the list shows them in the
    /// order they were found, not in the order of their names (M3's acceptance), and keeps it after a relaunch.
    @Test func modelsFoundTogetherKeepTheOrderTheyWereFound() throws {
        let servers = try #require(LaunchConfig.parseLocalServers(
            "ollama:qwen3:14b=ready,gemma3:12b=ready;lmstudio:qwen/qwen3-8b=notLoaded"))
        let r = try rig(rows: FakeLocalModelSource(servers: servers).rows)
        defer { r.d.cleanup() }
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma), r.ref(Self.lms)])
        #expect(r.relaunched().effective.rows.map(\.ref) == r.order)
    }

    /// A model that left (the server no longer lists it) and is found again is new: it lands at the bottom, below the
    /// models found while it was gone, as it would after a relaunch.
    @Test func aModelFoundAgainLandsAtTheBottom() throws {
        let r = try rig(rows: [r0(Self.qwen)])
        defer { r.d.cleanup() }
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma)])
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma)])
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen)])
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.lms)])
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.lms), r.row(Self.gemma)])
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.lms), r.ref(Self.gemma)])
        #expect(r.relaunched().effective.rows.map(\.ref) == r.order)
    }

    @Test func aRemovedModelIsNeverAddedAgain() throws {
        let r = try rig(rows: [r0(Self.qwen), r0(Self.gemma)])
        defer { r.d.cleanup() }
        #expect(r.ranking.remove(r.ref(Self.gemma)) == .saved)
        #expect(!r.order.contains(r.ref(Self.gemma)))
        #expect(r.ranking.effective.hidden == [r.ref(Self.gemma)])
        // The server stops listing it, then lists it again, ready: still not in the list.
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen)])
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma)])
        r.source.setStatus(.notRunning, of: Self.gemma)
        r.source.setStatus(.ready, of: Self.gemma)
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen)])
        // Nor after a relaunch, nor is it chosen for anything.
        let again = r.relaunched()
        #expect(again.effective.rows.map(\.ref) == [r.ref(.apple), r.ref(Self.qwen)])
        #expect(!again.ownReady.contains(r.ref(Self.gemma)))
    }

    @Test func addBringsARemovedModelBack() throws {
        let r = try rig(rows: [r0(Self.qwen), r0(Self.gemma)])
        defer { r.d.cleanup() }
        #expect(r.ranking.moveToTop(r.ref(Self.gemma)) == .saved)
        #expect(r.ranking.remove(r.ref(Self.gemma)) == .saved)
        #expect(r.ranking.add(r.ref(Self.gemma)) == .saved)
        // Back at the bottom, not at its old place, and ready to be used.
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma)])
        #expect(r.ranking.effective.hidden.isEmpty)
        #expect(r.ranking.ownReady.contains(r.ref(Self.gemma)))
    }

    /// An offered model (`mlx_lm.server`) the user added is a chosen row of the source; removed, it is offered again.
    @Test func anAddedOfferedModelIsChosenInTheSource() throws {
        let r = try rig(rows: [r0(Self.qwen)])
        defer { r.d.cleanup() }
        r.source.setOffered([Self.mlx])
        #expect(r.ranking.add(r.ref(Self.mlx)) == .saved)
        #expect(r.source.chosenOffered == [Self.mlx])
        #expect(r.order.last == r.ref(Self.mlx))
        #expect(r.ranking.remove(r.ref(Self.mlx)) == .saved)
        #expect(r.source.chosenOffered.isEmpty)
    }

    private func r0(_ key: ModelKey) -> LocalRow { LocalRow(key: key, status: .ready, displayName: key.model ?? "") }

    // MARK: Milestone 1's model at the top (pinFirstWhenFound)

    @Test func thePinnedModelGoesToTheTopWhenFoundAndThePinIsForgotten() throws {
        let r = try rig(rows: [r0(Self.qwen)], pin: "gemma3:12b")
        defer { r.d.cleanup() }
        // Not reported yet: nothing moves, the pin waits.
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen)])
        #expect(r.d.settings.pinFirstWhenFound == "gemma3:12b")
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma, .notRunning)])
        #expect(r.order == [r.ref(Self.gemma), r.ref(.apple), r.ref(Self.qwen)])
        #expect(r.d.settings.pinFirstWhenFound == nil && r.d.settings.pinFirstUntil == nil)
        // Once only: a later order by the user stays.
        #expect(r.ranking.moveDown(r.ref(Self.gemma)) == .saved)
        r.source.setStatus(.ready, of: Self.gemma)
        #expect(r.order == [r.ref(.apple), r.ref(Self.gemma), r.ref(Self.qwen)])
    }

    @Test func anExpiredPinIsForgottenWithoutAMove() throws {
        let r = try rig(rows: [r0(Self.qwen)], pin: "gemma3:12b", pinFor: 60)
        defer { r.d.cleanup() }
        r.d.clock.advance(61)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma)])
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen), r.ref(Self.gemma)])
        #expect(r.d.settings.pinFirstWhenFound == nil && r.d.settings.pinFirstUntil == nil)
    }

    @Test func aUserEditForgetsThePin() throws {
        let r = try rig(rows: [r0(Self.qwen)], pin: "gemma3:12b")
        defer { r.d.cleanup() }
        #expect(r.ranking.moveToTop(r.ref(Self.qwen)) == .saved)
        #expect(r.d.settings.pinFirstWhenFound == nil)
        r.d.clock.advance(60)
        r.source.setRows([r.row(Self.qwen), r.row(Self.gemma)])
        #expect(r.order == [r.ref(Self.qwen), r.ref(.apple), r.ref(Self.gemma)])
    }

    @Test func thePinNeverBringsBackARemovedModel() throws {
        let r = try rig(rows: [r0(Self.qwen), r0(Self.gemma)])
        defer { r.d.cleanup() }
        #expect(r.ranking.remove(r.ref(Self.gemma)) == .saved)
        r.d.settings.pinFirstWhenFound = "gemma3:12b"
        r.d.settings.pinFirstUntil = r.d.clock.date.addingTimeInterval(3600)
        r.ranking.refresh()
        r.source.setStatus(.notRunning, of: Self.gemma)
        #expect(r.order == [r.ref(.apple), r.ref(Self.qwen)])
        #expect(r.d.settings.pinFirstWhenFound == "gemma3:12b", "kept until it expires")
    }

    /// D3a: while sync is on and the account's list is still loading, the move waits, and the pin with it.
    @Test func thePinWaitsWhileTheListIsLoading() throws {
        var state = HeartbeatSyncState(syncOn: true, account: "acct", listReady: false)
        let r = try rig(rows: [r0(Self.qwen), r0(Self.gemma)], pin: "gemma3:12b", sync: { state })
        defer { r.d.cleanup() }
        #expect(r.d.settings.pinFirstWhenFound == "gemma3:12b")
        #expect(r.order.first != r.ref(Self.gemma))
        state.listReady = true
        r.ranking.refresh()
        #expect(r.order.first == r.ref(Self.gemma))
        #expect(r.d.settings.pinFirstWhenFound == nil)
    }
}
