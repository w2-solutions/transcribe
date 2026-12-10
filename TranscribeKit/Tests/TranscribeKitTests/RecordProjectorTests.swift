import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The V10 device fields in the record projection and in a fetched record's apply (`model-providers.md` §2.3, §2.4,
/// D29): `models` always goes out as stored; this device's own `choices` only while its copy belongs to the account
/// the store syncs with; another device's row holds exactly what the server holds; a missing field never clears this
/// device's own values; and `choicesAccount` is never cleared or moved to another account.
@Suite("Record projector: device models and choices")
@MainActor
struct RecordProjectorTests {
    static let account = String(repeating: "a1", count: 32)
    static let otherAccount = String(repeating: "b2", count: 32)
    static let models = Data(#"{"auto":true,"away":false,"rows":[{"f":1,"k":"apple","s":"r"}],"v":1}"#.utf8)
    static let choices = Data(#"{"marks":{},"v":1}"#.utf8)
    static let serverChoices = Data(#"{"marks":{},"prompt":{"by":"00000000-0000-4000-8000-000000000002","rev":3},"v":1}"#.utf8)

    @MainActor
    struct Harness {
        let root: URL
        let container: ModelContainer
        let store: LibraryStore
        var context: ModelContext { container.mainContext }
        var selfID: UUID { store.deviceRecordID! }
        var projector: RecordProjector { RecordProjector(context: context, localDeviceID: selfID) }

        /// A store on install id "mac" whose account row syncs with `account` (nil: none).
        init(account: String?) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("projector-\(UUID().uuidString)", isDirectory: true)
            container = try ModelContainerFactory.make(inMemory: true, url: nil)
            store = LibraryStore(context: container.mainContext, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                                 clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
            if let account {
                let row = SyncAccountState()
                container.mainContext.insert(row)
                row.accountHash = account
            }
            try container.mainContext.save()
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }

        @discardableResult
        func device(_ id: UUID, models: Data? = nil, choices: Data? = nil, choicesAccount: String? = nil) throws -> LibraryDevice {
            let d = LibraryDevice(id: id, kind: CaptureChannel.mac, appVersion: "0.6.0", summarizerRaw: "ready", now: Seeds.Dates.a)
            context.insert(d)
            d.modelsData = models
            d.choicesData = choices
            d.choicesAccount = choicesAccount
            try context.save()
            return d
        }

        func fields(_ id: UUID) throws -> [String: SyncValue] {
            RecordProjector.fields(try #require(projector.entity(SyncRecordID(type: .device, entityID: id))))
        }

        /// A fetched `Device` record for `id` with the given V10 fields (nil: the field is missing, as a V9 build's).
        func record(_ id: UUID, models: Data?, choices: Data?) -> SyncRecord {
            var f: [String: SyncValue] = ["kind": .string(CaptureChannel.mac), "appVersion": .string("0.6.1"),
                                          "summarizer": .string("ready"), "activeAt": .dateMillis(1_000),
                                          "createdAt": .dateMillis(500), "sv": .int(1)]
            if let models { f["models"] = .bytes(models) }
            if let choices { f["choices"] = .bytes(choices) }
            return SyncRecord(id: SyncRecordID(type: .device, entityID: id), fields: f)
        }

        func apply(_ record: SyncRecord, to id: UUID) throws {
            let e = try #require(projector.entity(record.id))
            var unresolved: [String: String] = [:]
            for g in SyncSchema.groupNames(.device) { store.remoteApply(group: g, of: record, to: e, unresolved: &unresolved) }
        }
    }

    static let otherID = UUID(uuidString: "D1000000-0000-4000-8000-000000000001")!

    // MARK: Projection

    @Test func choicesAreLeftOutWhileTheirAccountDiffers() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let own = try h.device(h.selfID, models: Self.models, choices: Self.choices, choicesAccount: Self.otherAccount)
        var f = try h.fields(h.selfID)
        #expect(f["models"] == .bytes(Self.models))
        #expect(f["choices"] == .null)   // left out: missing, never sent (the codec skips a null added field)

        // Edited with sync off: no account, still left out.
        own.choicesAccount = nil
        f = try h.fields(h.selfID)
        #expect(f["choices"] == .null)

        // Its copy belongs to the account the store syncs with: sent as stored.
        own.choicesAccount = Self.account
        f = try h.fields(h.selfID)
        #expect(f["choices"] == .bytes(Self.choices))
        // The hash follows what is sent: left out hashes as a row without choices.
        let with = RecordProjector.hashes(try #require(h.projector.entity(SyncRecordID(type: .device, entityID: h.selfID))))
        own.choicesAccount = Self.otherAccount
        let without = RecordProjector.hashes(try #require(h.projector.entity(SyncRecordID(type: .device, entityID: h.selfID))))
        own.choicesData = nil
        let none = RecordProjector.hashes(try #require(h.projector.entity(SyncRecordID(type: .device, entityID: h.selfID))))
        #expect(with != without && without == none)
    }

    @Test func noAccountSendsNoChoices() throws {
        let h = try Harness(account: nil)
        defer { h.cleanup() }
        try h.device(h.selfID, models: Self.models, choices: Self.choices, choicesAccount: Self.account)
        #expect(try h.fields(h.selfID)["choices"] == .null)
        #expect(RecordProjector.choicesCount(try #require(try h.store.deviceRow(h.selfID)), account: nil) == false)
    }

    /// Another device's row is never sent; it projects exactly what it holds, so it hashes as the server's record.
    @Test func anotherDevicesRowProjectsItsChoicesAsStored() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        try h.device(Self.otherID, models: Self.models, choices: Self.choices, choicesAccount: nil)
        let e = try #require(h.projector.entity(SyncRecordID(type: .device, entityID: Self.otherID)))
        #expect(!e.isSyncable)
        #expect(RecordProjector.fields(e)["choices"] == .bytes(Self.choices))
        #expect(RecordProjector.fields(e)["models"] == .bytes(Self.models))
        // Every entity of the type carries the account too.
        try h.device(h.selfID, choices: Self.choices, choicesAccount: Self.account)
        let all = try h.projector.all(.device)
        #expect(all.count == 2)
        #expect(all.allSatisfy { RecordProjector.fields($0)["choices"] == .bytes(Self.choices) })
    }

    /// The fake scenarios' snapshot of another device's records: each device syncs with its copy's account.
    @Test func theSnapshotSendsChoicesThatBelongToAnAccount() throws {
        let h = try Harness(account: nil)
        defer { h.cleanup() }
        try h.device(h.selfID, models: Self.models, choices: Self.choices, choicesAccount: Self.account)
        try h.device(Self.otherID, models: Self.models, choices: Self.choices, choicesAccount: nil)
        let records = try SyncSnapshot.deviceRecords(h.context)
        let own = try #require(records.first { $0.id.entityID == h.selfID })
        let other = try #require(records.first { $0.id.entityID == Self.otherID })
        #expect(own.fields["choices"] == .bytes(Self.choices) && other.fields["choices"] == .null)
        #expect(own.fields["models"] == .bytes(Self.models) && other.fields["models"] == .bytes(Self.models))
    }

    // MARK: Apply

    /// Another device's row takes exactly what the server holds, a missing field included (that device has none).
    @Test func anotherDevicesRowTakesTheServersValues() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let d = try h.device(Self.otherID, models: Self.models, choices: Self.choices)
        try h.apply(h.record(Self.otherID, models: nil, choices: Self.serverChoices), to: Self.otherID)
        #expect(d.modelsData == nil && d.choicesData == Self.serverChoices && d.choicesAccount == nil)
        #expect(d.appVersion == "0.6.1")
        let e = try #require(h.projector.entity(SyncRecordID(type: .device, entityID: Self.otherID)))
        #expect(RecordProjector.hashes(e) == SyncSchema.hashes(h.record(Self.otherID, models: nil, choices: Self.serverChoices)))
    }

    /// This device's own row: a missing field is never a clear. The account's record of this device holds the
    /// account's copy of its choices (D29), so a copy here that belongs to another account is replaced by it (that
    /// copy is still in its own account's zone), and the row's copy is then the account's.
    @Test func ownRowKeepsWhatAMissingFieldWouldLoseAndTakesTheAccountsOwnCopy() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let own = try h.device(h.selfID, models: Self.models, choices: Self.choices, choicesAccount: Self.otherAccount)
        try h.apply(h.record(h.selfID, models: nil, choices: nil), to: h.selfID)
        #expect(own.modelsData == Self.models && own.choicesData == Self.choices && own.choicesAccount == Self.otherAccount)

        try h.apply(h.record(h.selfID, models: Data("new".utf8), choices: Self.serverChoices), to: h.selfID)
        #expect(own.modelsData == Data("new".utf8))
        #expect(own.choicesData == Self.serverChoices && own.choicesAccount == Self.account)
    }

    /// A copy edited with sync off (no account) meets the account's record of this device: both are this device's own
    /// edits, so they merge by their stamps, and the copy is then the account's.
    @Test func ownRowEditedWithSyncOffMergesWithTheAccountsOwnCopy() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let me = h.selfID
        let apple = RowRef(device: me, key: .apple).string
        let qwen = RowRef(device: me, key: .local(.ollama, "qwen3:14b")).string
        let local = SharedChoices(list: .init(rev: 6, by: me, rows: [qwen, apple]),
                                  marks: [qwen: .init(rev: 2, by: me, gone: false)],
                                  prompt: .init(rev: 1, by: me, text: "Old."))
        let server = SharedChoices(list: .init(rev: 4, by: me, rows: [apple]),
                                   marks: [qwen: .init(rev: 3, by: me, gone: true)],
                                   prompt: .init(rev: 5, by: me, text: "Newer."))
        let own = try h.device(me, choices: ModelRowCodec.encode(local), choicesAccount: nil)
        try h.apply(h.record(me, models: nil, choices: ModelRowCodec.encode(server)), to: me)
        let merged = try #require(ModelRowCodec.decodeChoices(own.choicesData))
        #expect(merged.list == local.list && merged.prompt == server.prompt && merged.marks == server.marks)
        #expect(own.choicesAccount == Self.account)
    }

    /// While sync joins an account (no account in the store yet), this device's record fetched from that account's
    /// zone counts as the account's copy: `syncAccountHash` and the projector read the joining account.
    @Test func whileJoiningTheOwnRecordIsTheJoiningAccountsCopy() throws {
        let h = try Harness(account: nil)
        defer { h.cleanup() }
        h.store.joiningAccountHash = Self.account
        defer { h.store.joiningAccountHash = nil }
        #expect(h.store.syncAccountHash == Self.account)
        let own = try h.device(h.selfID, choices: Self.choices, choicesAccount: Self.otherAccount)
        let projector = RecordProjector(context: h.context, localDeviceID: h.selfID, joiningAccount: Self.account)
        let e = try #require(projector.entity(SyncRecordID(type: .device, entityID: h.selfID)))
        var unresolved: [String: String] = [:]
        for g in SyncSchema.groupNames(.device) {
            h.store.remoteApply(group: g, of: h.record(h.selfID, models: nil, choices: Self.serverChoices), to: e,
                                unresolved: &unresolved)
        }
        #expect(own.choicesData == Self.serverChoices && own.choicesAccount == Self.account)
        #expect(RecordProjector.fields(e)["choices"] == .bytes(Self.serverChoices))
    }

    /// This device's own row whose copy belongs to the account: the server's value (another copy of this install, a
    /// cloned Mac) replaces it, and the account stays.
    @Test func ownRowOfTheAccountTakesTheServersChoices() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let own = try h.device(h.selfID, choices: Self.choices, choicesAccount: Self.account)
        try h.apply(h.record(h.selfID, models: nil, choices: Self.serverChoices), to: h.selfID)
        #expect(own.choicesData == Self.serverChoices && own.choicesAccount == Self.account)
    }

    /// This device's own row made again from the server (a reinstall keeps the iPhone's install id): there is no copy
    /// here, so the account's own record of this device is taken, and it counts for that account, so nothing is lost
    /// and the row projects back to the server's hash.
    @Test func ownRowMadeFromTheServerTakesItsChoicesForTheAccount() throws {
        let h = try Harness(account: Self.account)
        defer { h.cleanup() }
        let record = h.record(h.selfID, models: Self.models, choices: Self.serverChoices)
        let e = h.store.remoteInsert(record)
        var unresolved: [String: String] = [:]
        for g in SyncSchema.groupNames(.device) { h.store.remoteApply(group: g, of: record, to: e, unresolved: &unresolved) }
        let own = try #require(try h.store.deviceRow(h.selfID))
        #expect(own.modelsData == Self.models && own.choicesData == Self.serverChoices && own.choicesAccount == Self.account)
        #expect(e.isSyncable)
        #expect(RecordProjector.hashes(e) == SyncSchema.hashes(record))
    }
}
