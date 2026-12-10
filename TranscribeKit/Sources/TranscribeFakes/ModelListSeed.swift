import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

/// The other devices of the model list in a fake run (`model-providers.md` §8 "Fake runs"): put in the fake iCloud by
/// `TRANSCRIBE_SYNC=fake:modelsAcrossDevices`, and stored on this device by the `modelsSyncOff` seed, where with sync
/// off the list shows only this device's own rows (D7). Their ids are never this device's own, which is derived from its
/// install id.
public extension Seeds.ID {
    /// "MacBook Pro": Apple's model and qwen3:14b ready, gemma3:12b ready but removed from the list; active 2 minutes
    /// before `now`, automatic summaries on. It holds the account's choices.
    static let modelsMacBookPro = UUID(uuidString: "E0000000-0000-4000-8000-000000000011")!
    /// An iPhone with Apple Intelligence off, last seen 3 hours before `now`; it reports no name.
    static let modelsIPhone = UUID(uuidString: "E0000000-0000-4000-8000-000000000012")!
    /// A Mac on an older version of Transcribe (no `models` field): its summarizer ready with Apple's model, seen a day
    /// before `now`.
    static let modelsOlderMac = UUID(uuidString: "E0000000-0000-4000-8000-000000000013")!
}

public extension Seeds {
    /// The custom summary instructions in the seeded choices.
    static let modelsCustomPrompt = "Keep it short. Put the action items first, each with who will do it."
    /// The model of the seeded removed row (on the MacBook Pro): offered under Add Model.
    static let modelsRemovedModel = "gemma3:12b"
}

extension SeedBuilder {
    /// Inserts the three other devices of the model list, as they would arrive from iCloud. The MacBook Pro's copy of
    /// the choices belongs to `account` (so it is sent and counts): the list at rev 3 (qwen3:14b on the MacBook Pro,
    /// then Apple's model there, the iPhone's and the older Mac's), the wait 0, gemma3:12b removed, and custom
    /// instructions.
    func modelListDevices(now: Date, account: String) {
        let secs = Int64(now.timeIntervalSince1970.rounded(.down))
        let day: Int64 = 24 * 3600
        let qwen = ModelKey.local(.ollama, "qwen3:14b")
        let gemma = ModelKey.local(.ollama, Seeds.modelsRemovedModel)

        let mbp = LibraryDevice(id: Seeds.ID.modelsMacBookPro, kind: CaptureChannel.mac, appVersion: "0.6.0",
                                summarizerRaw: SummarizerState.ready.rawValue, now: now.addingTimeInterval(-40 * 86_400))
        mbp.summaryModel = "qwen3:14b"
        mbp.activeAt = now.addingTimeInterval(-2 * 60)
        let report = DeviceReport(auto: true, name: "MacBook Pro", rows: [
            .init(k: ModelKey.apple.raw, s: RowStatus.ready.rawValue, f: secs - 30 * day, rs: secs - day,
                  p: "apple", m: "apple.coreAdvanced3"),
            .init(k: qwen.raw, s: RowStatus.ready.rawValue, f: secs - 10 * day, rs: secs - 3600,
                  p: "localServer", m: "qwen3:14b"),
            .init(k: gemma.raw, s: RowStatus.ready.rawValue, f: secs - 9 * day, rs: secs - 3600,
                  p: "localServer", m: Seeds.modelsRemovedModel),
        ])
        mbp.modelsData = ModelRowCodec.encode(report)
        let by = Seeds.ID.modelsMacBookPro
        let order = [RowRef(device: by, key: qwen), RowRef(device: by, key: .apple),
                     RowRef(device: Seeds.ID.modelsIPhone, key: .apple),
                     RowRef(device: Seeds.ID.modelsOlderMac, key: .apple)].map(\.string)
        let choices = SharedChoices(list: .init(rev: 3, by: by, rows: order, waitMin: 0),
                                    marks: [RowRef(device: by, key: gemma).string: .init(rev: 2, by: by, gone: true)],
                                    prompt: .init(rev: 1, by: by, text: Seeds.modelsCustomPrompt))
        mbp.choicesData = ModelRowCodec.encode(choices)
        mbp.choicesAccount = account
        context.insert(mbp)

        let phone = LibraryDevice(id: Seeds.ID.modelsIPhone, kind: CaptureChannel.iphone, appVersion: "0.6.0",
                                  summarizerRaw: SummarizerState.appleIntelligenceOff.rawValue,
                                  now: now.addingTimeInterval(-20 * 86_400))
        phone.activeAt = now.addingTimeInterval(-3 * 3600)
        phone.modelsData = ModelRowCodec.encode(DeviceReport(auto: true, rows: [
            .init(k: ModelKey.apple.raw, s: RowStatus.aiOff.rawValue, f: secs - 20 * day, p: "apple", m: "apple.core3"),
        ]))
        context.insert(phone)

        let older = LibraryDevice(id: Seeds.ID.modelsOlderMac, kind: CaptureChannel.mac, appVersion: "0.5.0",
                                  summarizerRaw: SummarizerState.ready.rawValue, now: now.addingTimeInterval(-60 * 86_400))
        older.summaryModel = "apple.coreAdvanced3"
        older.activeAt = now.addingTimeInterval(-86_400)
        context.insert(older)
    }
}
