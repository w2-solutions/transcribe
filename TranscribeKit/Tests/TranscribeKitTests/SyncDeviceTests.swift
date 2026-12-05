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

        /// Every device row a device holds, projected, by record name.
        func deviceRows(_ d: FakeDevice) -> [String: [String: SyncValue]] {
            let rows = (try? d.context.fetch(FetchDescriptor<LibraryDevice>())) ?? []
            return Dictionary(uniqueKeysWithValues: rows.map { row in
                (SyncRecordID(type: .device, entityID: row.id).recordName,
                 RecordProjector.fields(.device(row, isLocal: false)))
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
            #expect(onB.setSummarizer(.ready, model: "apple.core3"))   // no row yet: written at once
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
            // The iPhone, which cannot make summaries, sees the Mac making them.
            #expect(try t.a.store.summaryWait(here: .unsupported, syncOn: true)
                    == .making(DeviceInfo(id: try id(t.b), platform: .mac, activeAt: t.b.clock.date)))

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
            #expect(SyncSchema.groups(.device) == [g: ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt"]])
            #expect(SyncSchema.linkFields(.device).isEmpty && SyncSchema.addedFields(.device).isEmpty)
        }

        /// After the sync state is cleared, a full scan sees every device row with no state row. Only this device's own
        /// may go: a fresh join, an account merge (into another account), and Remove iCloud Copy then on again all
        /// leave the other devices' records alone, however stale this device's copies of them are. And this device's
        /// own row, meeting a stale server copy of itself with no agreed base, keeps its values and sends them back.
        @Test func aFreshJoinAMergeAndRemoveThenOnSendOnlyTheOwnRow() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            heartbeat(t.a).noteLaunch()
            heartbeat(t.b).setSummarizer(.ready, model: "apple.core3")   // B, the Mac, makes summaries
            await t.settleBoth()
            let (a, b) = (try name(t.a), try name(t.b))
            let tags = (await tag(t.cloud, a), await tag(t.cloud, b))
            #expect(tags.0 != nil && tags.1 != nil)
            let makingB = SummaryWait.making(DeviceInfo(id: try id(t.b), platform: .mac,
                                                        activeAt: try #require(row(t.b, try id(t.b))).activeAt))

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
            #expect(try c.store.summaryWait(here: .unsupported, syncOn: true) == makingB)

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
            #expect(try c.store.summaryWait(here: .unsupported, syncOn: true) == .noDevice)
            #expect(try c.store.summaryWait(here: .unsupported, syncOn: false) == .needsSync)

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
            #expect(try t.a.store.summaryWait(here: .unsupported, syncOn: true) == .noDevice)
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
            #expect(try t.a.store.summaryWait(here: .unsupported, syncOn: true) == makingB)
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
            #expect(beat.setSummarizer(.ready, model: "apple.core3"))
            #expect(row(d, id)?.summarizerRaw == "ready" && row(d, id)?.summaryModel == "apple.core3")
            #expect(activeAt() == d.clock.date)
            #expect(!beat.setSummarizer(.ready, model: "apple.core3"))
            #expect(beat.setSummarizer(.off, model: "apple.core3"))
            #expect(beat.setSummarizer(.off, model: nil))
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
            #expect(onOld.setSummarizer(.ready, model: "apple.core3"))
            #expect(!onOld.setSummarizer(.ready, model: "apple.core3"))
        }

        @Test func noInstallIDNoRecord() async throws {
            let cloud = FakeCloud()
            let nameless = try FakeDevice("", cloud: cloud, channel: CaptureChannel.iphone)
            let mac = try FakeDevice("Mac", cloud: cloud, channel: CaptureChannel.mac, clock: nameless.clock)
            defer { nameless.cleanup(); mac.cleanup() }
            #expect(nameless.store.deviceRecordID == nil)
            let beat = heartbeat(nameless)
            #expect(!beat.noteLaunch() && !beat.noteForeground() && !beat.tick())
            #expect(!beat.setSummarizer(.ready, model: "apple.core3"))
            #expect(nameless.count(LibraryDevice.self) == 0)

            heartbeat(mac).setSummarizer(.ready, model: "apple.core3")
            await nameless.sync.enable()
            await mac.sync.enable()
            await settle([nameless, mac])
            #expect(await cloudDevices(cloud).keys.sorted() == [try name(mac)])
            #expect(nameless.count(LibraryDevice.self) == 1)   // the Mac's row arrives; nothing goes back
            expectDevicesConverged([nameless, mac])
            #expect(try nameless.store.summaryWait(here: .unsupported, syncOn: true)
                    == .making(DeviceInfo(id: try id(mac), platform: .mac, activeAt: mac.clock.date)))
        }

        // MARK: The replay after an update

        /// B runs a build without device records (0.4.3) while A writes its own: B's fetch moves its token past it.
        func aDeviceWrittenWhileBRunsAnOlderBuild(_ t: TwoDevices) async throws {
            await t.b.transport.dropRecordTypes([.device])
            heartbeat(t.a).setSummarizer(.ready, model: "apple.core3")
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
            // catch-up (V9) refetches its three types after it, so four refetches in all.
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1 + SyncCoordinator.sharingTypes.count)
            #expect(row(t.b, try id(t.a))?.summarizerRaw == "ready")
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectDevicesConverged(t.devices)
            expectConverged(t.devices)

            // Never again: not later in this run, nor after a relaunch.
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1 + SyncCoordinator.sharingTypes.count)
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

        // MARK: Who the user waits for

        @Test func summaryWaitStates() {
            let now = Date(timeIntervalSince1970: 1_765_000_000)
            let me = UUID(), mac = UUID(), mac2 = UUID(), phone = UUID()
            func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
            func device(_ id: UUID, _ kind: String, _ state: SummarizerState?, _ activeAt: Date) -> DeviceDirectory.Device {
                DeviceDirectory.Device(id: id, kind: kind, summarizer: state, activeAt: activeAt)
            }
            func waitFor(_ devices: [DeviceDirectory.Device], here: SummarizerState = .unsupported, syncOn: Bool = true) -> SummaryWait {
                DeviceDirectory.summaryWait(here: here, syncOn: syncOn, devices: devices, selfID: me, now: now)
            }
            let minute: TimeInterval = 60, hour: TimeInterval = 3600, day: TimeInterval = 86_400
            let readyMac = device(mac, CaptureChannel.mac, .ready, ago(30 * minute))

            // 1. Ready here wins over everything, sync or not.
            #expect(waitFor([readyMac], here: .ready, syncOn: false) == .here)
            #expect(waitFor([readyMac], here: .ready) == .here)
            // 2. Sync off.
            for here in SummarizerState.allCases where here != .ready {
                #expect(waitFor([readyMac], here: here, syncOn: false) == .needsSync)
            }
            // 3. A ready device: making within 75 minutes (a Mac active 30 minutes ago), else waiting, newest first.
            #expect(waitFor([readyMac]) == .making(DeviceInfo(id: mac, platform: .mac, activeAt: ago(30 * minute))))
            #expect(waitFor([readyMac], here: .off) == .making(DeviceInfo(id: mac, platform: .mac, activeAt: ago(30 * minute))))
            #expect(waitFor([device(mac, "mac", .ready, ago(75 * minute))]) == .making(DeviceInfo(id: mac, platform: .mac, activeAt: ago(75 * minute))))
            #expect(waitFor([device(mac, "mac", .ready, ago(75 * minute + 1))])
                    == .waiting(DeviceInfo(id: mac, platform: .mac, activeAt: ago(75 * minute + 1))))
            #expect(waitFor([device(mac, "mac", .ready, ago(5 * hour)), device(mac2, "mac", .ready, ago(2 * hour))])
                    == .waiting(DeviceInfo(id: mac2, platform: .mac, activeAt: ago(2 * hour))))
            #expect(waitFor([device(phone, "iphone", .ready, ago(-10 * minute))])   // a clock running ahead
                    == .making(DeviceInfo(id: phone, platform: .iPhone, activeAt: ago(-10 * minute))))
            // A ready device beats a newer one that is getting ready.
            #expect(waitFor([device(mac, "mac", .ready, ago(5 * hour)), device(phone, "iphone", .preparing, ago(minute))])
                    == .waiting(DeviceInfo(id: mac, platform: .mac, activeAt: ago(5 * hour))))
            // Rows inactive for more than 30 days are ignored.
            #expect(waitFor([device(mac, "mac", .ready, ago(30 * day))]) == .waiting(DeviceInfo(id: mac, platform: .mac, activeAt: ago(30 * day))))
            #expect(waitFor([device(mac, "mac", .ready, ago(30 * day + 1))]) == .noDevice)
            // 4. Elsewhere states, newest first.
            #expect(waitFor([device(mac, "mac", .ready, ago(31 * day)), device(phone, "iphone", .preparing, ago(day))])
                    == .preparingElsewhere(DeviceInfo(id: phone, platform: .iPhone, activeAt: ago(day))))
            #expect(waitFor([device(mac, "mac", .off, ago(2 * hour)), device(mac2, "mac", .appleIntelligenceOff, ago(hour))])
                    == .aiOffElsewhere(DeviceInfo(id: mac2, platform: .mac, activeAt: ago(hour))))
            #expect(waitFor([device(mac, "mac", .off, ago(hour)), device(mac2, "mac", .appleIntelligenceOff, ago(2 * hour))])
                    == .offElsewhere(DeviceInfo(id: mac, platform: .mac, activeAt: ago(hour))))
            #expect(waitFor([device(mac, "mac", .unsupported, ago(minute)), device(mac2, "ipad", .off, ago(hour))])
                    == .offElsewhere(DeviceInfo(id: mac2, platform: .iPad, activeAt: ago(hour))))
            // 5. Nobody: no rows, only unsupported devices, this device's own row, or rows this build cannot read.
            #expect(waitFor([]) == .noDevice)
            #expect(waitFor([device(mac, "mac", .unsupported, ago(minute))]) == .noDevice)
            #expect(waitFor([device(me, "mac", .ready, ago(minute))]) == .noDevice)
            #expect(waitFor([device(mac, "mac", nil, ago(minute)), device(mac2, "watch", .ready, ago(minute))]) == .noDevice)
        }
    }
}
