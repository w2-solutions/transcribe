import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Device records (schema V8, `summaries.md` "Decisions: device records"): each device writes only its own `Device`
    /// record (`dv.<id>`, the id derived from its install id) on the heartbeat's cadence; the other devices' rows arrive
    /// only by fetch and are never sent, not even by a full scan after the sync state was cleared; a build without the
    /// type (0.4.3) drops them, and the `"devices"` catch-up brings them after the update. The directory says who the
    /// user waits for.
    @Suite("Sync: devices")
    @MainActor
    struct SyncDeviceTests {
        static let account = "account-1"

        // MARK: Helpers

        func id(_ d: FakeDevice) throws -> UUID { try #require(d.store.deviceRecordID) }
        func name(_ d: FakeDevice) throws -> String { SyncRecordID(type: .device, entityID: try id(d)).recordName }
        func heartbeat(_ d: FakeDevice, version: String = "0.5.0") -> DeviceHeartbeat {
            DeviceHeartbeat(store: d.store, appVersion: version)
        }

        /// The device records the cloud holds, by record name.
        func cloudDevices(_ cloud: FakeCloud, account: String = Self.account) async -> [String: [String: SyncValue]] {
            await cloud.records(account: account).filter { $0.key.hasPrefix("dv.") }
        }

        /// The server's change tag of a record (its system fields): unchanged means nobody saved it.
        func tag(_ cloud: FakeCloud, _ recordName: String, account: String = Self.account) async -> Data? {
            await cloud.record(account: account, recordName: recordName)?.systemFields
        }

        /// Every device row a device holds, projected, by record name. A null V10 field (`models`, `choices`) is left
        /// out, as on the wire: it is never sent, so the cloud's record has no such key.
        func deviceRows(_ d: FakeDevice) -> [String: [String: SyncValue]] {
            let rows = (try? d.context.fetch(FetchDescriptor<LibraryDevice>())) ?? []
            let added = SyncSchema.addedFields(.device)
            return Dictionary(uniqueKeysWithValues: rows.map { row in
                (SyncRecordID(type: .device, entityID: row.id).recordName,
                 RecordProjector.fields(.device(row, isLocal: false)).filter { !(added.contains($0.key) && $0.value == .null) })
            })
        }

        func row(_ d: FakeDevice, _ id: UUID) -> LibraryDevice? { try? d.store.deviceRow(id) }

        /// Every device holds the same device rows, and no other device's row waits to be sent anywhere.
        func expectDevicesConverged(_ devices: [FakeDevice], sourceLocation: SourceLocation = #_sourceLocation) {
            guard let first = devices.first else { return }
            for d in devices.dropFirst() {
                #expect(deviceRows(d) == deviceRows(first), "\(first.name) vs \(d.name)", sourceLocation: sourceLocation)
            }
            for d in devices {
                for row in d.stateRows() where row.type == .device && row.entityID != d.store.deviceRecordID {
                    #expect(row.pending == .none, "\(d.name) queued \(row.recordName)", sourceLocation: sourceLocation)
                }
            }
        }

        // MARK: Only the own record

        @Test func eachDeviceWritesOnlyItsOwnRecord() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            #expect(SyncRecordType.device.rawValue == "Device" && SyncRecordType.device.prefix == "dv")
            let onA = heartbeat(t.a), onB = heartbeat(t.b)
            #expect(onB.setReport(nil, legacy: .ready, model: "apple.core3"))   // no row yet: written at once
            #expect(onA.noteLaunch())
            await t.a.sync.flushAndEnqueue()
            #expect(await t.a.transport.pendingCount == 1)              // the heartbeat's save is a local change
            await t.settleBoth()

            let (a, b) = (try name(t.a), try name(t.b))
            let cloud = await cloudDevices(t.cloud)
            #expect(cloud.keys.sorted() == [a, b].sorted())
            #expect(cloud[a]?["kind"] == .string("iphone") && cloud[a]?["summarizer"] == .string("unsupported"))
            #expect(cloud[a]?["summaryModel"] == .null && cloud[a]?["appVersion"] == .string("0.5.0"))
            #expect(cloud[b]?["kind"] == .string("mac") && cloud[b]?["summarizer"] == .string("ready"))
            #expect(cloud[b]?["summaryModel"] == .string("apple.core3"))
            #expect(cloud[b]?["activeAt"] == .dateMillis(SyncValue.millis(t.b.clock.date)))
            #expect(deviceRows(t.a).count == 2)
            expectDevicesConverged(t.devices)
            expectConverged(t.devices)
            // The iPhone, which cannot make summaries, sees the Mac's row (a V9-style derived Apple row) making them.
            let wait = try t.a.otherDeviceWait()
            #expect(makingDevice(wait) == (try id(t.b)), "\(wait)")
            if case .elsewhere(let info, let model, _) = wait {
                #expect(info.platform == .mac && info.activeAt == t.b.clock.date && model == "Apple’s model")
            }

            // A change to another device's row here (never made by the app) is never sent, by the fast path or a scan.
            let bOnA = try #require(row(t.a, try id(t.b)))
            bOnA.appVersion = "stale"
            try t.a.context.save()
            let before = await tag(t.cloud, b)
            await t.a.sync.syncNow()
            #expect(await tag(t.cloud, b) == before)
            #expect(t.a.pending == 0)
            #expect(t.a.stateRow(SyncRecordID(type: .device, entityID: try id(t.b)))?.pending == SyncPending.none)

            // When B writes again, its record replaces A's changed copy: another device's record always takes the
            // server's copy.
            t.a.clock.advance(2 * 3600)
            #expect(onB.tick())
            await t.settleBoth()
            #expect(row(t.a, try id(t.b))?.appVersion == "0.5.0")
            #expect(row(t.a, try id(t.b))?.activeAt == row(t.b, try id(t.b))?.activeAt)
            expectDevicesConverged(t.devices)
        }

        /// The merge rule itself: another device's record takes the server's copy even when it changed here; this
        /// device's own keeps a local change and takes a change made only on the server.
        @Test func theMergeRuleOfADeviceRecord() {
            let g = SyncSchema.Group.body
            let base = [g: "base"], changedHere = [g: "here"], server = [g: "server"]
            #expect(MergePolicy.decide(type: .device, local: changedHere, base: base, server: server) == [g: .takeServer])
            #expect(MergePolicy.decide(type: .device, local: changedHere, base: [:], server: server) == [g: .takeServer])
            #expect(MergePolicy.decide(type: .device, local: changedHere, base: base, server: server, ownDevice: true)
                    == [g: .keepLocal])
            #expect(MergePolicy.decide(type: .device, local: changedHere, base: [:], server: server, ownDevice: true)
                    == [g: .keepLocal])
            #expect(MergePolicy.decide(type: .device, local: base, base: base, server: server, ownDevice: true)
                    == [g: .takeServer])
            #expect(MergePolicy.decide(type: .device, local: server, base: base, server: server) == [g: .same])
            #expect(SyncSchema.groups(.device) == [g: ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt",
                                                       "models", "choices"]])
            // V10's fields are added fields: a row without them hashes as a V8 or V9 build's (`SchemaTests`).
            #expect(SyncSchema.linkFields(.device).isEmpty && SyncSchema.addedFields(.device) == ["models", "choices"])
        }

        /// After the sync state is cleared, a full scan sees every device row with no state row. Only this device's own
        /// may go: a fresh join, an account merge (into another account), and Remove iCloud Copy then on again all
        /// leave the other devices' records alone, however stale this device's copies of them are. And this device's
        /// own row, meeting a stale server copy of itself with no agreed base, keeps its values and sends them back.
        @Test func aFreshJoinAMergeAndRemoveThenOnSendOnlyTheOwnRow() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            heartbeat(t.a).noteLaunch()
            heartbeat(t.b).setReport(nil, legacy: .ready, model: "apple.core3")   // B, the Mac, makes summaries
            await t.settleBoth()
            let (a, b) = (try name(t.a), try name(t.b))
            let tags = (await tag(t.cloud, a), await tag(t.cloud, b))
            #expect(tags.0 != nil && tags.1 != nil)
            let bID = try id(t.b)

            // A fresh join: C (a second Mac) has its own row before sync is on.
            let c = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, clock: t.a.clock)
            defer { c.cleanup() }
            heartbeat(c).noteLaunch()
            await c.sync.enable()
            await settle([t.a, t.b, c])
            #expect(await cloudDevices(t.cloud).keys.sorted() == [a, b, try name(c)].sorted())
            #expect(await tag(t.cloud, a) == tags.0)
            #expect(await tag(t.cloud, b) == tags.1)
            expectDevicesConverged([t.a, t.b, c])
            #expect(makingDevice(try c.otherDeviceWait()) == bID)

            // C's copies of A and B go stale (as they do when those devices write while C is asleep).
            for other in [t.a, t.b] { try #require(row(c, try id(other))).appVersion = "stale" }
            try c.context.save()

            // An account merge: C moves its library into account-2. Only C's own record goes there.
            await c.transport.signIn("account-2")
            #expect(c.sync.status == .paused(.accountChanged))
            await c.sync.resolveAccountChange(merge: true)
            await c.sync.syncNow()
            #expect(await cloudDevices(t.cloud, account: "account-2").keys.sorted() == [try name(c)])
            #expect(c.pending == 0)
            #expect(await tag(t.cloud, a) == tags.0)
            #expect(await tag(t.cloud, b) == tags.1)
            // C still holds B's row, but B is not a device of account-2: nobody there makes the summary.
            #expect(row(c, try id(t.b)) != nil)
            #expect(try c.otherDeviceWait() == .noModel)
            #expect(try c.otherDeviceWait(syncOn: false) == .needsSync)

            // Remove iCloud Copy, then on again: A's zone starts empty and gets only A's own record back.
            #expect(try t.b.store.deviceRow(try id(t.a)) != nil)
            try #require(row(t.b, try id(t.a))).appVersion = "stale"
            try t.b.context.save()
            try await t.b.sync.disable(removeCloudCopy: true)
            await t.b.sync.enable()
            #expect(await cloudDevices(t.cloud).keys.sorted() == [b])
            #expect(await cloudDevices(t.cloud)[b] == deviceRows(t.b)[b])
            #expect(t.b.pending == 0)

            // A's own row meets a stale server copy of itself with no agreed base (A turns sync on again after the
            // removal): it keeps its own values and sends them.
            await t.a.sync.syncNow()
            #expect(t.a.sync.status == .paused(.zoneRemoved))
            #expect(t.a.stateRows().isEmpty)
            // B's row from before the removal is not waited for until B's record is in the zone again.
            #expect(row(t.a, try id(t.b)) != nil)
            #expect(try t.a.otherDeviceWait() == .noModel)
            var stale = try #require(deviceRows(t.a)[a])
            stale["appVersion"] = .string("0.4.9")
            stale[SyncSchema.versionField] = .int(1)
            await t.cloud.inject(account: Self.account, SyncRecord(id: SyncRecordID(type: .device, entityID: try id(t.a)),
                                                                    fields: stale))
            await t.a.sync.enable()
            await t.settleBoth()
            #expect(await cloudDevices(t.cloud)[a]?["appVersion"] == .string("0.5.0"))
            #expect(row(t.a, try id(t.a))?.appVersion == "0.5.0")
            #expect(row(t.b, try id(t.a))?.appVersion == "0.5.0")   // B's stale copy took the server's
            expectDevicesConverged(t.devices)
            #expect(makingDevice(try t.a.otherDeviceWait()) == bID)
        }

        // MARK: Cadence

        @Test func heartbeatCadence() async throws {
            let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac)
            defer { d.cleanup() }
            let id = try id(d)
            let beat = heartbeat(d)
            func activeAt() -> Date? { row(d, id)?.activeAt }

            #expect(beat.noteLaunch())                       // no row: written
            #expect(activeAt() == d.clock.date)
            #expect(row(d, id)?.createdAt == d.clock.date)
            let created = d.clock.date
            #expect(!beat.noteLaunch() && !beat.noteForeground() && !beat.tick())

            d.clock.advance(15 * 60)                         // exactly 15 minutes: not over
            #expect(!beat.noteForeground())
            d.clock.advance(1)
            #expect(!beat.tick())                            // a poll tick waits for an hour
            #expect(beat.noteForeground())                   // coming to the front: over 15 minutes
            #expect(activeAt() == d.clock.date)

            d.clock.advance(59 * 60)
            #expect(!beat.tick())
            d.clock.advance(60)                              // exactly an hour: not over
            #expect(!beat.tick())
            d.clock.advance(1)
            #expect(beat.tick())                             // over an hour
            #expect(activeAt() == d.clock.date)

            // A change of what the device can do is written at once, and only when it changes.
            d.clock.advance(1)
            #expect(beat.setReport(nil, legacy: .ready, model: "apple.core3"))
            #expect(row(d, id)?.summarizerRaw == "ready" && row(d, id)?.summaryModel == "apple.core3")
            #expect(activeAt() == d.clock.date)
            #expect(!beat.setReport(nil, legacy: .ready, model: "apple.core3"))
            #expect(beat.setReport(nil, legacy: .off, model: "apple.core3"))
            #expect(beat.setReport(nil, legacy: .off, model: nil))
            #expect(row(d, id)?.summaryModel == nil)

            // An update (another app version) or another kind is written at the next call, however fresh the row.
            d.clock.advance(1)
            #expect(heartbeat(d, version: "0.5.1").tick())
            #expect(row(d, id)?.appVersion == "0.5.1")
            #expect(DeviceHeartbeat(store: d.store, appVersion: "0.5.1", kind: CaptureChannel.ipad).noteLaunch())
            #expect(row(d, id)?.kind == CaptureChannel.ipad)
            #expect(row(d, id)?.createdAt == created)
            #expect(d.count(LibraryDevice.self) == 1)
        }

        /// Two Macs cloned with Migration Assistant share an install id and so one record. A fetch replaces each one's
        /// row with the other's values; that alone never makes a heartbeat write again, so with both running and
        /// ticking every 60 s the record is written on the age rules (about hourly), not at every tick.
        @Test func clonedMacsWriteTheirSharedRecordOnTheCadence() async throws {
            let cloud = FakeCloud()
            let old = try FakeDevice("Clone", cloud: cloud, channel: CaptureChannel.mac)
            let new = try FakeDevice("Clone", cloud: cloud, channel: CaptureChannel.mac, clock: old.clock)
            defer { old.cleanup(); new.cleanup() }
            #expect(old.store.deviceRecordID == new.store.deviceRecordID && old.store.deviceRecordID != nil)
            let onOld = heartbeat(old, version: "0.5.0"), onNew = heartbeat(new, version: "0.5.1")
            await old.sync.enable()
            await new.sync.enable()
            #expect(onOld.noteLaunch())
            await settle([old, new])
            #expect(onNew.noteLaunch())                      // the row from the other Mac differs: written at launch
            await settle([old, new])
            #expect(old.store.deviceRecordID.flatMap { row(old, $0) }?.appVersion == "0.5.1")   // took the server's

            let start = await cloud.sequence(account: Self.account)
            var writes = (old: 0, new: 0)
            for _ in 0..<120 {                               // two hours of 60 s ticks on both Macs
                old.clock.advance(60)
                if onOld.tick() { writes.old += 1 }
                if onNew.tick() { writes.new += 1 }
                await settle([old, new])
            }
            #expect(writes.old <= 2 && writes.new <= 2, "\(writes)")
            #expect(writes.old + writes.new >= 1)            // still written at least hourly
            #expect(await cloud.sequence(account: Self.account) - start <= 8)

            // A change of what one Mac can do is still written at once.
            #expect(onOld.setReport(nil, legacy: .ready, model: "apple.core3"))
            #expect(!onOld.setReport(nil, legacy: .ready, model: "apple.core3"))
        }

        @Test func noInstallIDNoRecord() async throws {
            let cloud = FakeCloud()
            let nameless = try FakeDevice("", cloud: cloud, channel: CaptureChannel.iphone)
            let mac = try FakeDevice("Mac", cloud: cloud, channel: CaptureChannel.mac, clock: nameless.clock)
            defer { nameless.cleanup(); mac.cleanup() }
            #expect(nameless.store.deviceRecordID == nil)
            let beat = heartbeat(nameless)
            #expect(!beat.noteLaunch() && !beat.noteForeground() && !beat.tick())
            #expect(!beat.setReport(nil, legacy: .ready, model: "apple.core3"))
            #expect(nameless.count(LibraryDevice.self) == 0)

            heartbeat(mac).setReport(nil, legacy: .ready, model: "apple.core3")
            await nameless.sync.enable()
            await mac.sync.enable()
            await settle([nameless, mac])
            #expect(await cloudDevices(cloud).keys.sorted() == [try name(mac)])
            #expect(nameless.count(LibraryDevice.self) == 1)   // the Mac's row arrives; nothing goes back
            expectDevicesConverged([nameless, mac])
            #expect(makingDevice(try nameless.otherDeviceWait()) == (try id(mac)))
        }

        // MARK: The replay after an update

        /// B runs a build without device records (0.4.3) while A writes its own: B's fetch moves its token past it.
        func aDeviceWrittenWhileBRunsAnOlderBuild(_ t: TwoDevices) async throws {
            await t.b.transport.dropRecordTypes([.device])
            heartbeat(t.a).setReport(nil, legacy: .ready, model: "apple.core3")
            await t.settleBoth()
            #expect(t.b.count(LibraryDevice.self) == 0)
        }

        /// B updates: its account row comes through the V7 → V8 upgrade with no catch-up done (`MigrationV8Tests`).
        func updateB(_ t: TwoDevices) async throws {
            t.b.sync.account.catchUpsDone = nil
            try t.b.context.save()
            await t.b.relaunch()
        }

        @Test func anOlderBuildDropsDevicesAndTheReplayBringsThem() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try await aDeviceWrittenWhileBRunsAnOlderBuild(t)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)   // B joined fresh

            // Without the replay (the marker set): later fetches start from the token that moved past the record.
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(t.b.count(LibraryDevice.self) == 0)
            #expect(await t.b.transport.refetchCount == 0)

            // A failed replay sets nothing and is not tried again in the same run.
            try await updateB(t)
            await t.b.transport.failNextRefetch()
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(t.b.count(LibraryDevice.self) == 0 && t.b.sync.account.catchUpsDone == nil)
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1)

            // The next start: the record arrives once, nothing is sent, and the marker is set. The "sharing.v9"
            // catch-up (V9) refetches its three types after it, "devices.v10" (V10) the devices again, "spaces.v11"
            // (V11) its three types (no space exists, so it reads no recording), "profiles.v11" (V11) and
            // "profiles.v12" (V12) the voices and "tags.v13" (V13) the tags, so eleven refetches in all.
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1 + SyncCoordinator.sharingTypes.count + 4 + SyncCoordinator.spacesTypes.count)
            #expect(row(t.b, try id(t.a))?.summarizerRaw == "ready")
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectDevicesConverged(t.devices)
            expectConverged(t.devices)

            // Never again: not later in this run, nor after a relaunch.
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1 + SyncCoordinator.sharingTypes.count + 4 + SyncCoordinator.spacesTypes.count)
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)

            // A device joining with no engine state fetches every type itself: no replay.
            let c = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, clock: t.a.clock)
            defer { c.cleanup() }
            await c.sync.enable()
            #expect(await c.transport.refetchCount == 0)
            #expect(c.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(row(c, try id(t.a)) != nil)
        }

        /// V10 (`model-providers.md` §2.4): a V9 build fetched A's record and dropped its `models` and `choices`, with a
        /// base that agrees with the server, so no later fetch brings them. After the update, the `"devices.v10"`
        /// catch-up refetches every device record once and applies the fields; nothing is sent, and it never runs again.
        @Test func theV10CatchUpBringsTheFieldsAnOlderBuildDropped() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            #expect(heartbeat(t.a).setReport(nil, legacy: .ready, model: "apple.core3"))
            await t.settleBoth()
            let models = Data(#"{"auto":true,"away":false,"rows":[{"f":1,"k":"apple","s":"r"}],"v":1}"#.utf8)
            let choices = Data(#"{"marks":{},"v":1}"#.utf8)
            await t.b.transport.dropFields(["models", "choices"])
            let own = try #require(row(t.a, try id(t.a)))
            own.modelsData = models
            own.choicesData = choices
            own.choicesAccount = t.a.sync.account.accountHash
            try t.a.context.save()
            await t.settleBoth()
            await t.b.transport.dropFields([])
            let cloud = await cloudDevices(t.cloud)[try name(t.a)]
            #expect(cloud?["models"] == .bytes(models) && cloud?["choices"] == .bytes(choices))
            let aID = try id(t.a)
            #expect(row(t.b, aID)?.modelsData == nil && row(t.b, aID)?.choicesData == nil)
            #expect(t.b.pending == 0)

            // A later fetch does not bring them: nothing changed on the server.
            await t.b.sync.syncNow()
            #expect(row(t.b, aID)?.modelsData == nil)

            // B updates to V10: its account row has every catch-up but the new one.
            t.b.sync.account.catchUpsDone = (t.b.sync.account.catchUpsDone ?? []).filter { $0 != SyncCoordinator.CatchUp.devicesV10 }
            try t.b.context.save()
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(row(t.b, aID)?.modelsData == models && row(t.b, aID)?.choicesData == choices)
            // `choicesAccount` is local only: another device's row never holds one.
            #expect(row(t.b, aID)?.choicesAccount == nil)
            // In any order: "devices.v10" is done after "profiles.v11" here (only the V10 marker was taken out).
            #expect(Set(t.b.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectDevicesConverged(t.devices)

            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)
        }

        /// V10 (`model-providers.md` §4 "Sending at once"): a device row write followed by `sendDeviceNow` is in iCloud
        /// when the call returns, with nothing left to send.
        @Test func sendDeviceNowSendsTheOwnRowAtOnce() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            #expect(heartbeat(t.a).setReport(nil, legacy: .ready, model: "apple.core3"))
            await t.settleBoth()
            let own = try #require(row(t.a, try id(t.a)))
            own.modelsData = Data(#"{"auto":true,"away":true,"rows":[],"v":1}"#.utf8)
            try t.a.context.save()
            await t.a.sync.sendDeviceNow()
            #expect(await cloudDevices(t.cloud)[try name(t.a)]?["models"] == .bytes(own.modelsData!))
            #expect(t.a.pending == 0)
        }

        // MARK: Who the user waits for

        /// D12: a ready iPhone never makes a recording older than its 30-day window by itself, so the wait of such a
        /// recording never names it ("Apple’s model on your iPhone will make this summary soon"); a recent one does.
        @Test func summaryWaitNeverNamesAHandheldForAnOldRecording() {
            let now = Date(timeIntervalSince1970: 1_765_000_000)
            let me = UUID(), phone = UUID()
            let at = Int64(now.timeIntervalSince1970) - 86_400
            let report = DeviceReport(auto: true, rows: [DeviceReport.Row(k: "apple", s: "r", f: at, rs: at, p: "apple",
                                                                           m: "apple.core3")])
            let devices = [DeviceSnapshot(id: me, platform: .mac, createdAt: now.addingTimeInterval(-864_000), activeAt: now,
                                          report: DeviceReport(auto: true, rows: [DeviceReport.Row(k: "apple", s: "a", f: at)])),
                           DeviceSnapshot(id: phone, platform: .iPhone, createdAt: now.addingTimeInterval(-864_000),
                                          activeAt: now.addingTimeInterval(-60), report: report)]
            let list = ModelList.effective(selfID: me, devices: devices, syncOn: true, now: now)
            func wait(madeAgo days: Double) -> SummaryWait {
                let createdAt = now.addingTimeInterval(-days * 86_400)
                let input = ModelChooser.Input(list: list, selfID: me, selfAuto: true, ownReady: [], recordingID: me,
                                               dueAt: createdAt, firstSeenHere: now.addingTimeInterval(-3600),
                                               createdAt: createdAt, automatic: true, now: now)
                let route = ModelChooser.choose(input).choice
                return DeviceDirectory.summaryWait(route: route, list: list, selfID: me, syncOn: true, createdAt: createdAt,
                                                   now: now)
            }
            // 45 days old: the chooser passed the iPhone over, and so does the wait.
            #expect(wait(madeAgo: 45) == .noModel)
            // A day old: past its hand-over, the iPhone is still the one that can make it.
            guard case .elsewhere(let info, let model, _) = wait(madeAgo: 1) else {
                Issue.record("not the iPhone: \(wait(madeAgo: 1))")
                return
            }
            #expect(info.id == phone && model == "Apple’s model")
        }

        /// Who the user waits for, from a recording's route (`DeviceDirectory.summaryWait`, `model-providers.md` §8).
        @Test func summaryWaitStates() {
            let now = Date(timeIntervalSince1970: 1_765_000_000)
            let me = UUID(), mac = UUID(), mac2 = UUID(), phone = UUID()
            let minute: TimeInterval = 60, hour: TimeInterval = 3600, day: TimeInterval = 86_400
            func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
            func device(_ id: UUID, _ platform: DevicePlatform, _ rows: [(ModelKey, RowStatus)], _ activeAt: Date,
                        auto: Bool = true, away: Bool = false, name: String? = nil,
                        job: DeviceReport.Job? = nil) -> DeviceSnapshot {
                let at = Int64(ago(day).timeIntervalSince1970)
                let report = DeviceReport(auto: auto, away: away, name: name, job: job, rows: rows.map {
                    DeviceReport.Row(k: $0.0.raw, s: $0.1.rawValue, f: at, rs: $0.1 == .ready ? at : nil, p: "apple",
                                     m: "apple.core3")
                })
                return DeviceSnapshot(id: id, platform: platform, createdAt: ago(10 * day), activeAt: activeAt,
                                      report: report)
            }
            /// The wait of a recording made now that none of this device's rows can make (it has none).
            func waitFor(_ devices: [DeviceSnapshot], syncOn: Bool = true, labels: [UUID: String] = [:]) -> SummaryWait {
                let list = ModelList.effective(selfID: me, devices: devices, syncOn: syncOn, now: now)
                let input = ModelChooser.Input(list: list, selfID: me, selfAuto: true, ownReady: [], recordingID: me,
                                               dueAt: now, firstSeenHere: now, createdAt: now, automatic: true, now: now)
                return DeviceDirectory.summaryWait(route: ModelChooser.choose(input).choice, list: list, selfID: me,
                                                   syncOn: syncOn, labels: labels, now: now)
            }
            func info(_ id: UUID, _ platform: DevicePlatform, _ activeAt: Date, _ label: String? = nil) -> DeviceInfo {
                DeviceInfo(id: id, platform: platform, activeAt: activeAt, label: label)
            }
            let qwen = ModelKey.local(.ollama, "qwen3:14b")

            // 1. A route that runs (or backs off) a row of this device: `.here`, with the row's model.
            let ownList = ModelList.effective(selfID: me, devices: [device(me, .mac, [(qwen, .ready)], now)],
                                              syncOn: false, now: now)
            let ownRow = RowRef(device: me, key: qwen)
            #expect(DeviceDirectory.summaryWait(route: .run(ownRow, plan: [ownRow]), list: ownList, selfID: me,
                                                syncOn: false, now: now) == .here("qwen3:14b"))
            #expect(DeviceDirectory.summaryWait(route: .backoff(until: now), list: ownList, selfID: me, syncOn: false,
                                                now: now) == .here(nil))
            #expect(DeviceDirectory.summaryWait(route: .waitForHigher(ownRow, until: ago(-hour)), list: ownList,
                                                selfID: me, syncOn: false, now: now)
                    == .waitingHigher(nil, model: "qwen3:14b", until: ago(-hour)))
            // 2. Sync off: only this device counts, so nothing can arrive.
            let readyMac = device(mac, .mac, [(qwen, .ready)], ago(2 * minute), name: "MacBook Pro")
            #expect(waitFor([readyMac], syncOn: false) == .needsSync)
            // 3. An available row on another device: it has until its hand-over (D9), named by the model and the
            // device's label.
            #expect(waitFor([readyMac], labels: [mac: "MacBook Pro"])
                    == .elsewhere(info(mac, .mac, ago(2 * minute), "MacBook Pro"), model: "qwen3:14b",
                                  until: ago(2 * minute).addingTimeInterval(SummaryPolicy.freshFor)))
            // A clock running ahead counts as now.
            #expect(makingDevice(waitFor([device(phone, .iPhone, [(.apple, .ready)], ago(-10 * minute))])) == phone)
            // Another device reports a job on this recording (D30).
            let working = device(mac, .mac, [(qwen, .ready)], ago(minute), job: .init(r: me, s: Int64(ago(5 * minute).timeIntervalSince1970)))
            #expect(waitFor([working]) == .working(info(mac, .mac, ago(minute)), model: "qwen3:14b"))
            // 4. No row available: the first other device's row that could make it, top first.
            #expect(waitFor([device(mac, .mac, [(qwen, .ready)], ago(2 * hour))])
                    == .notOpen(info(mac, .mac, ago(2 * hour)), model: "qwen3:14b"))
            #expect(waitFor([device(mac, .mac, [(qwen, .ready)], ago(minute), away: true)])
                    == .notOpen(info(mac, .mac, ago(minute)), model: "qwen3:14b"))
            #expect(waitFor([device(mac, .mac, [(.apple, .ready)], ago(hour), auto: false)])
                    == .offElsewhere(info(mac, .mac, ago(hour))))
            #expect(waitFor([device(phone, .iPhone, [(.apple, .preparing)], ago(day))])
                    == .preparingElsewhere(info(phone, .iPhone, ago(day))))
            #expect(waitFor([device(mac2, .mac, [(.apple, .aiOff)], ago(hour))])
                    == .aiOffElsewhere(info(mac2, .mac, ago(hour))))
            // A server that is not running there is skipped for the next row.
            #expect(waitFor([device(mac, .mac, [(qwen, .notRunning), (.apple, .aiOff)], ago(hour))])
                    == .aiOffElsewhere(info(mac, .mac, ago(hour))))
            // Rows of devices not seen for more than 30 days are ignored.
            #expect(waitFor([device(mac, .mac, [(qwen, .ready)], ago(30 * day))])
                    == .notOpen(info(mac, .mac, ago(30 * day)), model: "qwen3:14b"))
            #expect(waitFor([device(mac, .mac, [(qwen, .ready)], ago(30 * day + 1))]) == .noModel)
            // 5. Nobody: no rows, only rows that can't run, or only this device's own.
            #expect(waitFor([]) == .noModel)
            #expect(waitFor([device(mac, .mac, [(qwen, .notRunning)], ago(minute))]) == .noModel)
            #expect(waitFor([device(me, .mac, [(qwen, .ready)], ago(minute))]) == .noModel)
            #expect(waitFor([device(mac, .mac, [(.unknown("future|x"), .ready)], ago(minute))]) == .noModel)
        }
    }
}
