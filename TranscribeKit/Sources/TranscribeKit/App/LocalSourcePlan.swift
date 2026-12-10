import Foundation
import TranscribeCore

/// Which source of model-server models and which server app opener a run gets (`model-providers.md`, blueprint §5
/// "Composition"). `Composition` follows it; it lives here so a test can prove the rule without the app.
///
/// A fake-engine or UI-test run never gets the real detector (`LocalModelHub`, which looks at this Mac's ports) or the
/// real app opener (which opens Ollama or LM Studio): a Debug build shares this Mac with the installed app, and a test
/// run must never reach a real server or open a real app.
public enum LocalSourcePlan: Equatable, Sendable {
    /// No model servers: the iPhone and the iPad (local servers are Mac only), and a Release build's fake-engine or
    /// UI-test run (a Release build has no fakes).
    case none
    /// A DEBUG fake-engine or UI-test run on the Mac: `FakeLocalModelSource` with these servers (empty without
    /// `TRANSCRIBE_LOCAL_SERVERS`) and `FakeServerAppOpener`, which opens nothing.
    case fake([FakeLocalServer])
    /// Any other Mac run: `LocalModelHub` and the Mac's `ServerAppOpener`.
    case real

    public static func choose(config: LaunchConfig, platform: DevicePlatform, debugBuild: Bool) -> LocalSourcePlan {
        guard platform == .mac else { return .none }
        if config.useFakeEngine || config.uiTesting {
            return debugBuild ? .fake(config.localServers ?? []) : .none
        }
        return .real
    }

    /// The plan builds the real detector and the real app opener.
    public var isReal: Bool { self == .real }
}

/// What `AppEnvironment` hands the factory of the real model-server source (`LocalModelHub`, built by the Mac app):
/// the settings it keeps its addresses and kinds in, and this Mac's local rows as its stored report last held them.
@MainActor
public struct LocalSourceSetup {
    /// Per-Mac settings: `localServerAddresses` and `serverKinds` (never synced).
    public let settings: AppSettings
    /// This Mac's local rows as last reported (its stored `DeviceReport`), in order: they keep their place and read
    /// "Server not running" until their server is looked at, so "Open Ollama" can be asked about a server that is not
    /// running at launch.
    public let known: [ModelKey]
}

extension LibraryStore {
    /// This device's model-server rows (`.local` keys) in its stored report, in order; empty without a report.
    func ownReportedLocalKeys() -> [ModelKey] {
        guard let id = deviceRecordID, let row = try? deviceRow(id),
              let report = ModelRowCodec.decodeReport(row.modelsData) else { return [] }
        var out: [ModelKey] = []
        for r in report.rows {
            let key = ModelKey(r.k)
            guard case .local = key, !out.contains(key) else { continue }
            out.append(key)
        }
        return out
    }
}
