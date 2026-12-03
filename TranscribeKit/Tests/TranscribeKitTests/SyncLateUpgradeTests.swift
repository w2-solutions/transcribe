import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The late-upgrade backfill (catch-up `"recordingFields.v8"`, `summaries.md` "Decisions: sync"). B fetched the
    /// recordings on a build that did not know `summary` (0.4.3) or `tagIDs` (0.3.8): it holds nil with bases that agree
    /// with the server, and nothing fetches those records again. After its upgrade, the first run reads only `summary`,
    /// `tagIDs` and `folderID` by id and writes what it finds, queuing nothing and moving no token, change tag or
    /// pending flag.
    @MainActor
    final class LateUpgradeBox {
        var data: Data?
    }

    @Suite("Sync: late-upgrade backfill")
    @MainActor
    struct SyncLateUpgradeTests {
        private static let account = "account-1"
        private typealias G = SyncSchema.Group

        // MARK: Helpers

        private func recID(_ id: UUID) -> SyncRecordID { SyncRecordID(type: .recording, entityID: id) }

        private func server(_ t: TwoDevices, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: Self.account, recordName: recID(id).recordName))
        }

        /// A ready summary `device` makes of the recording now, written as a job would; returns the stored bytes.
        @discardableResult
        private static func summarise(_ id: UUID, on device: FakeDevice, title: String, overview: String = "They went through the plan.",
                               sourceLocation: SourceLocation = #_sourceLocation) throws -> Data {
            let r = try #require(device.recording(id), sourceLocation: sourceLocation)
            let by = RecordingSummary.Provenance(device: try #require(device.store.deviceRecordID), channel: device.channel,
                                                 provider: "apple", model: "apple.core3", inputs: SummaryInputs.make(r).hash,
                                                 promptVersion: 1, madeAt: device.clock.date, how: .auto)
            let s = RecordingSummary.ready(title: title, overview: overview, keyPoints: ["It works"], method: .structured, by: by)
            #expect(try device.store.writeSummary(s, recordingID: id, expected: r.summaryData, inputsHash: by.inputs),
                    sourceLocation: sourceLocation)
            return try #require(device.recording(id)?.summaryData, sourceLocation: sourceLocation)
        }

        private func tags(_ names: [String], on device: FakeDevice) throws -> [UUID] {
            try names.map { try device.store.createTag(name: $0) }
        }

        private func search(_ text: String, on device: FakeDevice) throws -> [UUID] {
            LibraryQuery(searchText: text).apply(to: try device.context.fetch(FetchDescriptor<Recording>())).map(\.id)
        }

        /// B fetches what changed as a build that knows neither `summary` nor `tagIDs` does: it ends with neither, with
        /// bases and change tags that agree with the server.
        private func fetchAsAnOlderBuild(_ t: TwoDevices, sourceLocation: SourceLocation = #_sourceLocation) async {
            await t.b.transport.dropFields(["summary", "tagIDs"])
            await t.b.sync.syncNow()
            await t.b.transport.dropFields([])
            #expect(t.b.pending == 0, sourceLocation: sourceLocation)
        }

        /// B updates to V8: its account row comes through the V7 → V8 upgrade with no catch-up done, and it relaunches.
        private func upgradeB(_ t: TwoDevices) async throws {
            t.b.sync.account.catchUpsDone = nil
            try t.b.context.save()
            await t.b.relaunch()
        }

        // MARK: Summaries

        @Test func aLateUpgradedDeviceBackfillsSummaries() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            #expect(t.b.recording(t.r1)?.summaryData == nil)
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.summary] == nil)
            #expect(try search("zebra", on: t.b).isEmpty)
            let rowBefore = try #require(t.b.stateRow(recID(t.r1)))
            let systemFields = rowBefore.systemFields

            // Without the backfill nothing brings it: later fetches start past the record.
            await t.b.sync.syncNow()
            #expect(t.b.recording(t.r1)?.summaryData == nil)

            try await upgradeB(t)
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(await t.b.transport.fetchFieldsAsked == [2])   // r1 and r2: neither summary nor tags known
            let r = try #require(t.b.recording(t.r1))
            #expect(r.summaryData == data)
            #expect(r.autoTitle == "Zebra review" && r.isTitleAuto)
            #expect(r.searchText.hasPrefix("zebra review\n"))
            #expect(try search("zebra", on: t.b) == [t.r1])
            let row = try #require(t.b.stateRow(recID(t.r1)))
            #expect(row.baseHashes[G.summary] == SyncSchema.hashes(try await server(t, t.r1))[G.summary])
            #expect(row.systemFields == systemFields)
            #expect(t.b.recording(t.r2)?.summaryData == nil)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            await t.settleBoth()
            expectConverged(t.devices)
        }

        @Test func theBackfillClosesTheTagsGap() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            let primary = try #require(t.a.recording(t.r1)?.folder?.id)
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            #expect(t.b.recording(t.r1)?.tagIDSet == [primary])   // the primary only
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.tags] == nil)

            try await upgradeB(t)
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            let r = try #require(t.b.recording(t.r1))
            #expect(r.tagIDSet == Set(ids))
            #expect(r.folder?.id == primary)
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.tags] == SyncSchema.hashes(try await server(t, t.r1))[G.tags])
            #expect(t.b.recording(t.r2)?.tagIDs == nil)   // the server has no list for it
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
            await t.settleBoth()
            expectConverged(t.devices)
        }

        /// The list is written only with the primary tag this device holds: a partial whose `folderID` is another one
        /// (the record changed after this device's last fetch) leaves the tags unknown, for the next fetch to merge.
        @Test func theBackfillWritesATagListOnlyWithTheFolderItAgreesWith() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            let backfill = RecordingFieldsBackfill(store: t.b.store, detector: t.b.sync.detector, clock: t.b.clock.appClock)
            #expect(try backfill.candidates().map(\.entityID).sorted { $0.uuidString < $1.uuidString }
                    == [t.r1, t.r2].sorted { $0.uuidString < $1.uuidString })
            var partial = try await server(t, t.r1)
            partial.systemFields = nil
            partial.fields = partial.fields.filter { RecordingFieldsBackfill.keys.contains($0.key) }
            var moved = partial
            moved.fields["folderID"] = .string(UUID().uuidString)
            #expect(try await backfill.apply([moved]) == RecordingFieldsBackfill.Outcome())
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.tags] == nil)
            #expect(try await backfill.apply([partial]) == RecordingFieldsBackfill.Outcome(summaries: 0, tagLists: 1))
            #expect(t.b.recording(t.r1)?.tagIDSet == Set(ids))
            #expect(try backfill.candidates().count == 2)   // r1 still for its summary, which the server does not have
            #expect(try await backfill.apply([partial]) == RecordingFieldsBackfill.Outcome())   // known now: not written again
            #expect(t.b.pending == 0)
        }

        /// The server's list may lack the server's own folder: 0.3.8 moved the recording after a V6 device wrote the list,
        /// and leaves the list alone. A fetch adds the primary tag to such a list (`RemoteApplier.reconcileTags`), so the
        /// backfill does too, and the list then goes out like the fetch's would.
        @Test func theBackfillKeepsThePrimaryTagInTheList() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            let moved = try t.a.store.createTag(name: "Clients")
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            let record = try await server(t, t.r1)
            var fields = record.fields
            fields.removeValue(forKey: "tagIDs")
            fields["folderID"] = .string(moved.uuidString)
            await t.cloud.injectUpdate(account: Self.account, SyncRecord(id: record.id, fields: fields))   // 0.3.8's move
            await fetchAsAnOlderBuild(t)
            #expect(t.b.recording(t.r1)?.folder?.id == moved)
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            let listed = try #require(try await server(t, t.r1).fields["tagIDs"]?.stringsValue)
            #expect(Set(listed) == Set(ids.map(\.uuidString)))   // the server's list lacks its own folder

            try await upgradeB(t)
            await t.b.sync.start()
            let r = try #require(t.b.recording(t.r1))
            #expect(r.tagIDs.map(Set.init) == Set(ids + [moved]))
            #expect(r.folder?.id == moved)
            let sent = try #require(try await server(t, t.r1).fields["tagIDs"]?.stringsValue)
            #expect(Set(sent) == Set((ids + [moved]).map(\.uuidString)))
            #expect(t.b.pending == 0)
            await t.settleBoth()
            #expect(t.a.recording(t.r1)?.tagIDSet == Set(ids + [moved]))
            expectConverged(t.devices)
        }

        /// A folder change made here that has not gone yet (the device holds another primary tag than the server's)
        /// leaves the tags unknown: the server's list belongs to the server's folder, not to this device's.
        @Test func theBackfillLeavesTheTagsToAFolderChangeWaitingToGo() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            let other = try t.a.store.createTag(name: "Clients")
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            try t.b.store.move(recordingID: t.r1, toFolder: other)   // tags never written here: only the folder moves
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            let backfill = RecordingFieldsBackfill(store: t.b.store, detector: t.b.sync.detector, clock: t.b.clock.appClock)
            var partial = try await server(t, t.r1)
            partial.systemFields = nil
            partial.fields = partial.fields.filter { RecordingFieldsBackfill.keys.contains($0.key) }
            #expect(SyncSchema.hashes(partial.fields, type: .recording)[G.folder] == t.b.stateRow(recID(t.r1))?.baseHashes[G.folder])
            #expect(try await backfill.apply([partial]) == RecordingFieldsBackfill.Outcome())
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            #expect(t.b.recording(t.r1)?.folder?.id == other)
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.tags] == nil)

            await t.b.sync.start()
            #expect(t.b.recording(t.r1)?.folder?.id == other)
            await t.settleBoth()
            #expect(t.b.recording(t.r1)?.folder?.id == other)
            expectConverged(t.devices)
        }

        /// Only `.ready` recordings with system fields and no pending or parked delete are read, and the same rule holds
        /// again when the read is applied.
        @Test func theBackfillSkipsRowsSyncIsNotToTouch() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            let backfill = RecordingFieldsBackfill(store: t.b.store, detector: t.b.sync.detector, clock: t.b.clock.appClock)
            func candidates() throws -> Set<UUID> { Set(try backfill.candidates().map(\.entityID)) }
            #expect(try candidates() == [t.r1, t.r2])
            let row1 = try #require(t.b.stateRow(recID(t.r1))), row2 = try #require(t.b.stateRow(recID(t.r2)))
            let r2 = try #require(t.b.recording(t.r2))

            row1.pending = .delete
            #expect(try candidates() == [t.r2])
            var partial = try await server(t, t.r1)
            partial.systemFields = nil
            partial.fields = partial.fields.filter { RecordingFieldsBackfill.keys.contains($0.key) }
            #expect(try await backfill.apply([partial]) == RecordingFieldsBackfill.Outcome())   // checked again at apply
            #expect(t.b.recording(t.r1)?.summaryData == nil && row1.baseHashes[G.summary] == nil)
            row1.pending = .parkedDelete
            #expect(try candidates() == [t.r2])
            row1.pending = .none

            r2.stage = .matching
            #expect(try candidates() == [t.r1])
            r2.stage = .ready
            let fields = row2.systemFields
            row2.systemFields = nil
            #expect(try candidates() == [t.r1])
            row2.systemFields = fields
            #expect(try candidates() == [t.r1, t.r2])
            #expect(try await backfill.apply([partial]) == RecordingFieldsBackfill.Outcome(summaries: 1, tagLists: 0))
        }

        /// More recordings than one read batch (200) and one apply chunk (100): every one is read once and written.
        @Test func theBackfillCrossesBatchAndChunkBoundaries() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            var made: [UUID: Data] = [:]
            for i in 0..<203 {
                let id = try t.a.record([])
                made[id] = try Self.summarise(id, on: t.a, title: "Batch \(i)")
            }
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            #expect(made.keys.allSatisfy { t.b.recording($0)?.summaryData == nil })
            try await upgradeB(t)
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.fetchFieldsAsked == [205])   // r1, r2 and the 203
            #expect(await t.b.transport.fetchFieldsBatches == [200, 5])
            for (id, data) in made { #expect(t.b.recording(id)?.summaryData == data, "\(id)") }
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
        }

        @Test func theBackfillQueuesNothingWhenTheServerHasNoSummary() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            await fetchAsAnOlderBuild(t)
            let bases = t.b.stateRows().reduce(into: [String: [String: String]]()) { $0[$1.recordName] = $1.baseHashes }
            try await upgradeB(t)
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            for id in [t.r1, t.r2] {
                #expect(t.b.recording(id)?.summaryData == nil && t.b.recording(id)?.tagIDs == nil)
                let row = try #require(t.b.stateRow(recID(id)))
                #expect(row.baseHashes[G.summary] == nil && row.baseHashes[G.tags] == nil)
            }
            #expect(t.b.stateRows().reduce(into: [String: [String: String]]()) { $0[$1.recordName] = $1.baseHashes } == bases)
            #expect(t.b.sync.pendingCount() == 0)
            #expect(await t.b.transport.pendingCount == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
        }

        /// The backfill runs by itself here (its run's fetch failed, so no catch-up ran yet) with a local change waiting
        /// to go: the engine state (and so the change token), the transport's pending list, every row's change tag and
        /// pending flag stay as they were, and no fetch or send happens.
        @Test func theBackfillLeavesEngineStateTokensAndPendingAlone() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            try t.b.store.rename(id: t.r2, title: "Edited on B")   // while sync does not run: the full scan queues it
            await t.cloud.setNetworkDown(true)
            await t.b.sync.start()   // the fetch and the send fail: no catch-up has run in this run
            await t.cloud.setNetworkDown(false)
            for _ in 0..<20 { await Task.yield() }
            #expect(await t.b.transport.fetchFieldsCount == 0)
            #expect(t.b.sync.account.catchUpsDone == nil)
            let engineState = t.b.sync.account.engineState
            let transportPending = await t.b.transport.pendingCount
            let fetches = await t.b.transport.fetchCount, sends = await t.b.transport.sendCount
            let rows = t.b.stateRows().reduce(into: [String: (Data?, SyncPending)]()) { $0[$1.recordName] = ($1.systemFields, $1.pending) }
            #expect(transportPending == 1 && t.b.stateRow(recID(t.r2))?.pending == .save)

            await t.b.sync.runCatchUpsIfNeeded()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == data)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.sync.account.engineState == engineState)
            #expect(await t.b.transport.pendingCount == transportPending)
            #expect(await t.b.transport.fetchCount == fetches)
            #expect(await t.b.transport.sendCount == sends)
            for row in t.b.stateRows() {
                let before = try #require(rows[row.recordName], "\(row.recordName)")
                #expect(row.systemFields == before.0 && row.pending == before.1, "\(row.recordName)")
            }
            #expect(t.b.sync.pendingCount() == 1)   // only the rename

            await t.settleBoth()
            #expect(t.a.recording(t.r2)?.title == "Edited on B")
            expectConverged(t.devices)
        }

        // MARK: When it runs

        @Test func aFailedBackfillIsRetriedAtTheNextStartOnly() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            await t.b.transport.failNextFetchFields()
            await t.b.sync.start()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == nil)
            #expect(t.b.sync.account.catchUpsDone == [SyncCoordinator.CatchUp.devices])   // the device replay went through
            // Not again in the same run.
            await t.b.sync.syncNow()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == nil)

            // The next start reads it once and sets the marker.
            await t.b.relaunch()
            await t.b.sync.start()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == data)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            await t.b.sync.syncNow()
            #expect(await t.b.transport.fetchFieldsCount == 1)
            // Never again after that.
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.fetchFieldsCount == 0)
            expectConverged(t.devices)
        }

        @Test func noBackfillAfterAFreshJoin() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            let ids = try tags(["Work"], on: t.a)
            try t.a.store.setTags(recordingID: t.r2, tagIDs: Set(ids))
            await t.a.sync.syncNow()
            #expect(await t.b.transport.fetchFieldsCount == 0)   // B joined fresh in `make`
            let c = try FakeDevice("C", cloud: t.cloud, channel: CaptureChannel.mac, clock: t.a.clock)
            defer { c.cleanup() }
            await c.sync.enable()
            #expect(await c.transport.fetchFieldsCount == 0)
            #expect(c.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(c.recording(t.r1)?.summaryData == data)   // the full fetch brought both
            #expect(c.recording(t.r2)?.tagIDSet == Set(ids))
            await c.relaunch()
            await c.sync.syncNow()
            #expect(await c.transport.fetchFieldsCount == 0)

            // Sync on again after Remove iCloud Copy is a fresh join too.
            try await c.sync.disable(removeCloudCopy: true)
            await c.sync.enable()
            #expect(await c.transport.fetchFieldsCount == 0)
            #expect(c.sync.account.catchUpsDone == SyncCoordinator.catchUps)
        }

        // MARK: Races and gaps

        /// Sync turned off while the read is out: nothing the read brought is written, and the marker stays unset, so the
        /// next start reads again.
        @Test func aBackfillWhoseSyncStoppedWritesNothing() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            let b = t.b
            await b.transport.setFetchFieldsHook { try? await b.sync.disable(removeCloudCopy: false) }
            let bases = b.stateRows().reduce(into: [String: [String: String]]()) { $0[$1.recordName] = $1.baseHashes }
            await b.sync.start()
            #expect(await b.transport.fetchFieldsCount == 1)
            #expect(b.recording(t.r1)?.summaryData == nil)
            #expect(b.stateRows().reduce(into: [String: [String: String]]()) { $0[$1.recordName] = $1.baseHashes } == bases)
            #expect(!(b.sync.account.catchUpsDone ?? []).contains(SyncCoordinator.CatchUp.recordingFields))

            await b.sync.enable()
            #expect(await b.transport.fetchFieldsCount == 2)
            #expect(b.recording(t.r1)?.summaryData == data)
            #expect(b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
        }

        /// Sync stopped and started again while the read was out (here Remove iCloud Copy and sync on again; an account
        /// merge is the same): what the old run read never lands in the new run's rows. Applied there it would show A's
        /// summary with a base that agrees, so it would never be sent to the new zone.
        @Test func aBackfillReadInARunThatEndedWritesNothingIntoTheNext() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try Self.summarise(t.r1, on: t.a, title: "Zebra review")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            let b = t.b
            await b.transport.setFetchFieldsHook {
                try? await b.sync.disable(removeCloudCopy: true)
                await b.sync.enable()
            }
            await b.sync.start()
            #expect(await b.transport.fetchFieldsCount == 1)
            #expect(b.stateRow(recID(t.r1))?.systemFields != nil)   // the new run sent r1 to the new zone
            #expect(b.recording(t.r1)?.summaryData == nil)
            #expect(b.stateRow(recID(t.r1))?.baseHashes[G.summary] == nil)
            #expect(try await server(t, t.r1).fields["summary"] == nil)
        }

        /// A full fetch lands between the backfill's read (the server's S1) and its apply, bringing S2, a summary made
        /// again on A meanwhile. The apply sees the summary known and leaves it: S2 everywhere.
        @Test func aFullFetchBetweenReadAndApplyWins() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try Self.summarise(t.r1, on: t.a, title: "Alpha notes")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            let a = t.a, bTransport = t.b.transport, r1 = t.r1
            let second = SyncSuites.LateUpgradeBox()
            await bTransport.setFetchFieldsHook {
                second.data = try? Self.summarise(r1, on: a, title: "Beta notes", overview: "They changed the plan.")
                await a.sync.syncNow()
                try? await bTransport.fetchChanges()
            }
            await t.b.sync.start()
            let made = try #require(second.data)
            #expect(made != first)
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == made)
            #expect(t.b.recording(t.r1)?.autoTitle == "Beta notes")
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            await t.settleBoth()
            for d in t.devices { #expect(d.recording(t.r1)?.summaryData == made, "\(d.name)") }
            #expect(try await server(t, t.r1).fields["summary"]?.bytesValue == made)
            expectConverged(t.devices)
        }

        /// The read comes back without `summary` (as an older server or a partial answer might): nothing is written and
        /// the base stays unknown, so B's own first summary later still goes out as a create, meets the server's S1, and
        /// S1 survives everywhere.
        @Test func fetchFieldsWithoutTheKeyKeepsTheServersSummary() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try Self.summarise(t.r1, on: t.a, title: "Alpha notes")
            await t.a.sync.syncNow()
            await fetchAsAnOlderBuild(t)
            try await upgradeB(t)
            await t.b.transport.dropFields(["summary"])
            await t.b.sync.start()
            await t.b.transport.dropFields([])
            #expect(await t.b.transport.fetchFieldsCount == 1)
            #expect(t.b.recording(t.r1)?.summaryData == nil)
            #expect(t.b.stateRow(recID(t.r1))?.baseHashes[G.summary] == nil)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)

            try Self.summarise(t.r1, on: t.b, title: "Beta notes")
            await t.b.sync.syncNow()
            #expect(t.b.recording(t.r1)?.summaryData == first)
            await t.settleBoth()
            for d in t.devices { #expect(d.recording(t.r1)?.summaryData == first, "\(d.name)") }
            #expect(try await server(t, t.r1).fields["summary"]?.bytesValue == first)
            expectConverged(t.devices)
        }
    }
}
