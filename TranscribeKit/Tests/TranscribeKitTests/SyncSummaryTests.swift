import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Summaries (schema V8) sync as the recording's `summary` group: one JSON value holding the summary, its title and
    /// its provenance (`summaries.md` "Decisions: sync"). The first summary to reach iCloud is kept; in a conflict a
    /// ready summary beats a declined one for the same inputs; a record without the field never clears one; and a
    /// recording's first summary always goes out as a create, so it meets the server's copy.
    @Suite("Sync: summaries")
    @MainActor
    struct SyncSummaryTests {
        // MARK: Helpers

        private func recordName(_ id: UUID) -> String { SyncRecordID(type: .recording, entityID: id).recordName }

        /// The server's copy of a recording.
        private func server(_ t: TwoDevices, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: "account-1", recordName: recordName(id)))
        }

        /// A summary `device` would make of the recording now (its current inputs), ready with `title`, or declined.
        private func summary(on device: FakeDevice, _ id: UUID, title: String? = nil, declined: Bool = false,
                             model: String = "apple.core3") throws -> RecordingSummary {
            let r = try #require(device.recording(id))
            let by = RecordingSummary.Provenance(device: try #require(device.store.deviceRecordID),
                                                 channel: device.channel, provider: "apple", model: model,
                                                 inputs: SummaryInputs.make(r).hash, promptVersion: 1,
                                                 madeAt: device.clock.date, how: .auto)
            if declined { return .declined(.refused, method: .structured, by: by) }
            return .ready(title: title, overview: "They went through the plan.", keyPoints: ["It works"],
                          method: .structured, by: by)
        }

        /// Writes `s` on `device` as a summary job would (the compare-and-set over what the device holds now) and returns
        /// the stored bytes.
        @discardableResult
        private func write(_ s: RecordingSummary, on device: FakeDevice, _ id: UUID,
                           sourceLocation: SourceLocation = #_sourceLocation) throws -> Data {
            let expected = device.recording(id)?.summaryData
            #expect(try device.store.writeSummary(s, recordingID: id, expected: expected, inputsHash: s.by.inputs),
                    sourceLocation: sourceLocation)
            return try #require(device.recording(id)?.summaryData, sourceLocation: sourceLocation)
        }

        /// Every device and the server hold `data` for the recording, with the automatic title it gives.
        private func expectSummary(_ t: TwoDevices, _ id: UUID, _ data: Data, title: String?,
                                   sourceLocation: SourceLocation = #_sourceLocation) async throws {
            for d in t.devices {
                #expect(d.recording(id)?.summaryData == data, "\(d.name)", sourceLocation: sourceLocation)
                #expect(d.recording(id)?.autoTitle == title, "\(d.name) title", sourceLocation: sourceLocation)
            }
            #expect(try await server(t, id).fields["summary"]?.bytesValue == data, "server", sourceLocation: sourceLocation)
        }

        /// The ids of `device`'s recordings that a library search for `text` finds.
        private func search(_ text: String, on device: FakeDevice) throws -> [UUID] {
            LibraryQuery(searchText: text).apply(to: try device.context.fetch(FetchDescriptor<Recording>())).map(\.id)
        }

        /// A save by 0.4.3, which does not know `summary`: the server's fields with `change` applied and the summary
        /// left out, so the server keeps it (as CloudKit does: `FakeCloud.injectUpdate`).
        private func olderBuildSaves(_ t: TwoDevices, _ id: UUID, _ change: (inout [String: SyncValue]) -> Void) async throws {
            let record = try await server(t, id)
            var fields = record.fields
            fields.removeValue(forKey: "summary")
            change(&fields)
            await t.cloud.injectUpdate(account: "account-1", SyncRecord(id: record.id, fields: fields))
        }

        /// Makes `device` hold the recording as a device that fetched it on 0.4.3 does: no summary, with a base and
        /// change tag that agree with the server's current copy. It fetches with the field dropped, then upgrades.
        private func fetchAsAnOlderBuild(_ device: FakeDevice, _ id: UUID) async throws {
            await device.transport.dropFields(["summary"])
            await device.sync.syncNow()
            await device.transport.dropFields([])
            #expect(device.recording(id)?.summaryData == nil)
            #expect(device.stateRow(SyncRecordID(type: .recording, entityID: id))?.baseHashes[SyncSchema.Group.summary] == nil)
            #expect(device.pending == 0)
        }

        // MARK: Merge rules

        @Test func theSummaryGroupTakesTheServersCopyWhenBothChanged() {
            let base = ["meta": "m", "title": "t", "fav": "f", "folder": "d", "result": "r", "summary": "s0"]
            func decide(local: [String: String], base: [String: String] = base, server: [String: String]) -> MergePolicy.Action? {
                MergePolicy.decide(type: .recording, local: local, base: base, server: server)["summary"]
            }
            let mine = base.merging(["summary": "s1"]) { $1 }, theirs = base.merging(["summary": "s2"]) { $1 }
            #expect(decide(local: mine, server: theirs) == .takeServer)   // the first to reach iCloud is kept
            #expect(decide(local: mine, server: base) == .keepLocal)      // a remake here goes out
            #expect(decide(local: base, server: theirs) == .takeServer)
            var none = base
            none.removeValue(forKey: "summary")
            #expect(decide(local: mine, base: none, server: theirs) == .takeServer)   // both first summaries
            #expect(decide(local: mine, base: none, server: none) == .keepLocal)      // the server has none
            #expect(decide(local: mine, base: [:], server: theirs) == .takeServer)    // never agreed
            // Other groups keep the device-saving-now rule.
            #expect(MergePolicy.decide(type: .recording, local: mine.merging(["title": "t1"]) { $1 }, base: base,
                                       server: theirs.merging(["title": "t2"]) { $1 })["title"] == .keepLocal)
        }

        @Test func aReadyBeatsADeclinedOnlyForTheSameInputs() throws {
            let device = UUID()
            func by(_ inputs: String) -> RecordingSummary.Provenance {
                .init(device: device, channel: "mac", provider: "apple", model: "m", inputs: inputs, promptVersion: 1,
                      madeAt: Seeds.Dates.d, how: .auto)
            }
            let ready = try RecordingSummary.ready(title: "T", overview: "O", method: .structured, by: by("h1:a")).encode()
            let otherReady = try RecordingSummary.ready(title: "U", overview: "P", method: .structured, by: by("h1:a")).encode()
            let declined = try RecordingSummary.declined(.refused, method: .structured, by: by("h1:a")).encode()
            let declinedNewer = try RecordingSummary.declined(.guardrail, method: .structured, by: by("h1:b")).encode()
            #expect(RemoteApplier.keepsLocalSummary(local: ready, server: declined))
            #expect(!RemoteApplier.keepsLocalSummary(local: ready, server: declinedNewer))
            #expect(!RemoteApplier.keepsLocalSummary(local: ready, server: otherReady))
            #expect(!RemoteApplier.keepsLocalSummary(local: declined, server: ready))
            #expect(!RemoteApplier.keepsLocalSummary(local: declined, server: declinedNewer))
            #expect(RemoteApplier.keepsLocalSummary(local: declined, server: nil))   // missing is never a clear
            #expect(!RemoteApplier.keepsLocalSummary(local: nil, server: ready))
            #expect(!RemoteApplier.keepsLocalSummary(local: nil, server: nil))
        }

        @Test func aFirstSummaryForcesACreate() {
            let base = ["meta": "m", "title": "t", "tags": "g"]
            let row = SyncRecordState(recordName: "rec.x", type: .recording, entityID: UUID(), now: Seeds.Dates.d)
            row.systemFields = Data("tag:1".utf8)
            row.baseHashes = base
            let sending = base.merging(["summary": "s"]) { $1 }
            #expect(SyncCoordinator.forcesCreate(type: .recording, row: row, sending: sending))
            #expect(!SyncCoordinator.forcesCreate(type: .recording, row: row, sending: base))   // no summary
            #expect(!SyncCoordinator.forcesCreate(type: .speaker, row: row, sending: sending))
            row.baseHashes = sending                                                            // a remake
            #expect(!SyncCoordinator.forcesCreate(type: .recording, row: row, sending: sending.merging(["summary": "s2"]) { $1 }))
            row.baseHashes = base
            row.systemFields = nil                                                              // a create anyway
            #expect(!SyncCoordinator.forcesCreate(type: .recording, row: row, sending: sending))
        }

        // MARK: Two devices

        @Test func aSummaryReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try write(try summary(on: t.a, t.r1, title: "Zebra review"), on: t.a, t.r1)
            await t.settleBoth()
            try await expectSummary(t, t.r1, data, title: "Zebra review")
            #expect(t.b.recording(t.r1)?.storedSummary == RecordingSummary.read(data))
            #expect(t.b.recording(t.r1)?.isTitleAuto == true)
            #expect(t.b.recording(t.r2)?.summaryData == nil)
            expectConverged(t.devices)
        }

        @Test func anArrivingAutoTitleIsSearchable() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            #expect(try search("zebra", on: t.b).isEmpty)
            try write(try summary(on: t.a, t.r1, title: "Zebra review"), on: t.a, t.r1)
            await t.settleBoth()
            #expect(t.b.recording(t.r1)?.searchText.hasPrefix("zebra review\n") == true)
            #expect(try search("zebra", on: t.b) == [t.r1])
            // The summary's text is not searchable, only its title.
            #expect(try search("went through the plan", on: t.b).isEmpty)
        }

        /// Both devices summarise one recording before either hears of the other. A's summary reaches iCloud first; B's
        /// meets it, either when B fetches first or when B's forced create conflicts with it (no fetch first), and B
        /// takes A's.
        @Test(arguments: [false, true])
        func theFirstToReachICloudIsKept(conflict: Bool) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            try write(try summary(on: t.b, t.r1, title: "Beta notes", model: "apple.other"), on: t.b, t.r1)
            await t.a.sync.syncNow()
            if conflict {
                await t.b.sync.flushAndEnqueue()
                try await t.b.transport.sendChanges()   // no fetch first: the forced create meets A's copy
            } else {
                await t.b.sync.syncNow()
            }
            #expect(t.b.recording(t.r1)?.summaryData == first)
            #expect(try await server(t, t.r1).fields["summary"]?.bytesValue == first)
            await t.settleBoth()
            try await expectSummary(t, t.r1, first, title: "Alpha notes")
            for d in t.devices {
                #expect(try search("alpha", on: d) == [t.r1], "\(d.name)")
                #expect(try search("beta", on: d).isEmpty, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// The device whose summary lost takes the server's and sends nothing: no write reaches iCloud, nothing pending.
        @Test(arguments: [false, true])
        func theLoserSendsNothingBack(conflict: Bool) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            try write(try summary(on: t.b, t.r1, title: "Beta notes"), on: t.b, t.r1)
            await t.a.sync.syncNow()
            let before = await t.cloud.sequence(account: "account-1")
            if conflict {
                await t.b.sync.flushAndEnqueue()
                try await t.b.transport.sendChanges()
            } else {
                await t.b.sync.syncNow()
            }
            #expect(t.b.recording(t.r1)?.summaryData == first)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: "account-1") == before)
            await t.settleBoth()
            #expect(await t.cloud.sequence(account: "account-1") == before)
            expectConverged(t.devices)
        }

        /// A summary made again (by hand, or for changed inputs) replaces the old one on every device, and its title the
        /// old title, in search too.
        @Test func aSummaryMadeAgainReplacesTheOldEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let old = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            await t.settleBoth()
            try await expectSummary(t, t.r1, old, title: "Alpha notes")
            let again = try write(try summary(on: t.b, t.r1, title: "Gamma notes"), on: t.b, t.r1)
            #expect(again != old)
            await t.settleBoth()
            try await expectSummary(t, t.r1, again, title: "Gamma notes")
            for d in t.devices {
                #expect(try search("gamma", on: d) == [t.r1], "\(d.name)")
                #expect(try search("alpha", on: d).isEmpty, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// A record without the field at all (0.4.3 creating it from scratch, as after re-joining) is unknown, never a
        /// clear: every device keeps its summary, and one sends it back.
        @Test func aRecordWithoutTheFieldNeverClearsAKnownSummary() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            await t.settleBoth()
            let record = try await server(t, t.r1)
            var fields = record.fields
            fields.removeValue(forKey: "summary")
            fields["title"] = .string("Re-created")
            await t.cloud.inject(account: "account-1", SyncRecord(id: record.id, fields: fields))
            #expect(try await server(t, t.r1).fields["summary"] == nil)
            await t.settleBoth()
            try await expectSummary(t, t.r1, data, title: "Alpha notes")
            for d in t.devices { #expect(d.recording(t.r1)?.title == "Re-created", "\(d.name)") }
            expectConverged(t.devices)
        }

        /// 0.4.3 re-saving a recording (a new title) never sends `summary`, so the server keeps it and no device loses
        /// it; the title arrives.
        @Test func anOlderBuildsResaveKeepsTheSummary() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let data = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            await t.settleBoth()
            try await olderBuildSaves(t, t.r1) { $0["title"] = .string("From 0.4.3") }
            await t.settleBoth()
            try await expectSummary(t, t.r1, data, title: "Alpha notes")
            for d in t.devices {
                #expect(d.recording(t.r1)?.title == "From 0.4.3", "\(d.name)")
                #expect(d.recording(t.r1)?.displayTitle == "From 0.4.3", "\(d.name): a typed title wins")
            }
            expectConverged(t.devices)
        }

        /// B fetched the recording while it ran 0.4.3, after A's summary reached iCloud: it holds none, with a base and
        /// a change tag that agree with the server. After its upgrade it makes its own first summary; a plain save
        /// would go through and replace A's everywhere. The forced create meets A's copy instead, and A's is kept.
        @Test func aFirstSummaryAlwaysMeetsTheServersCopy() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try write(try summary(on: t.a, t.r1, title: "Alpha notes"), on: t.a, t.r1)
            await t.a.sync.syncNow()
            try await fetchAsAnOlderBuild(t.b, t.r1)
            let row = try #require(t.b.stateRow(SyncRecordID(type: .recording, entityID: t.r1)))
            #expect(row.systemFields == (try await server(t, t.r1)).systemFields)   // a plain save would go through
            try write(try summary(on: t.b, t.r1, title: "Beta notes"), on: t.b, t.r1)
            await t.b.sync.syncNow()
            #expect(t.b.recording(t.r1)?.summaryData == first)
            await t.settleBoth()
            try await expectSummary(t, t.r1, first, title: "Alpha notes")
            expectConverged(t.devices)
        }

        /// A first summary on a settled recording meets a server copy with none, merges and goes out again. That is by
        /// design, not a conflict: no problem is noted (Settings → iCloud shows none) and the follow-up backoff does not
        /// move on. With one attempt per send (as `CKSyncEngine`), the follow-up's resend is covered too.
        @Test(arguments: [3, 1])
        func aFirstSummaryShowsNoSyncProblem(attemptsPerSend: Int) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            await t.a.transport.setMaxAttemptsPerSend(attemptsPerSend)
            let viaFollowUp = attemptsPerSend == 1
            if viaFollowUp { t.a.sync.followUpDelays = [.milliseconds(1)] }
            #expect(t.a.sync.lastError == nil)
            let problems = t.a.sync.problemCount
            for (id, title) in [(t.r1, "Alpha notes"), (t.r2, "Beta notes")] {
                let data = try write(try summary(on: t.a, id, title: title), on: t.a, id)
                let row = try #require(t.a.stateRow(SyncRecordID(type: .recording, entityID: id)))
                #expect(row.systemFields != nil && row.baseHashes[SyncSchema.Group.summary] == nil, "a forced create")
                await t.a.sync.syncNow()
                if viaFollowUp {
                    await t.a.sync.followUpTask?.value
                } else {
                    // No follow-up has run: what the send left is what Settings shows.
                    #expect(t.a.sync.lastError == nil, "\(title)")
                    #expect(t.a.sync.followUpAttempt == 0, "\(title)")
                }
                #expect(t.a.sync.problemCount == problems, "\(title)")
                #expect(t.a.sync.lastError == nil, "\(title)")
                #expect(t.a.pending == 0, "\(title)")
                #expect(try await server(t, id).fields["summary"]?.bytesValue == data, "\(title)")
            }
            await t.settleBoth()
            expectConverged(t.devices)
        }

        enum ReadyPath: String, CaseIterable, Sendable {
            /// Both start with none; the declined one reaches iCloud first.
            case declinedFirst
            /// Both start with none; the ready one reaches iCloud first.
            case readyFirst
            /// The declined one is on the server; the ready device fetched the record as 0.4.3 and its first summary
            /// goes out as a forced create.
            case forcedCreate
        }

        /// The iPhone's model declines a recording the Mac summarises, from the same inputs: whichever reaches iCloud
        /// first, the ready summary is kept everywhere.
        @Test(arguments: ReadyPath.allCases)
        func aReadyIsNeverReplacedByADeclined(path: ReadyPath) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let (phone, mac) = (t.a, t.b)
            let ready: Data
            switch path {
            case .declinedFirst, .readyFirst:
                try write(try summary(on: phone, t.r1, declined: true, model: "apple.small"), on: phone, t.r1)
                ready = try write(try summary(on: mac, t.r1, title: "Alpha notes"), on: mac, t.r1)
                if path == .declinedFirst {
                    await phone.sync.syncNow()
                    await mac.sync.syncNow()   // meets the declined copy: keeps its ready one and sends it
                    #expect(mac.recording(t.r1)?.summaryData == ready)
                } else {
                    await mac.sync.syncNow()
                    await phone.sync.syncNow()   // its declined one meets the ready copy and takes it
                    #expect(phone.recording(t.r1)?.summaryData == ready)
                }
            case .forcedCreate:
                try write(try summary(on: phone, t.r1, declined: true, model: "apple.small"), on: phone, t.r1)
                await phone.sync.syncNow()
                try await fetchAsAnOlderBuild(mac, t.r1)
                ready = try write(try summary(on: mac, t.r1, title: "Alpha notes"), on: mac, t.r1)
                await mac.sync.syncNow()
                #expect(mac.recording(t.r1)?.summaryData == ready)
            }
            await t.settleBoth()
            try await expectSummary(t, t.r1, ready, title: "Alpha notes")
            #expect(try search("alpha", on: phone) == [t.r1])
            expectConverged(t.devices)
        }

        /// B names a speaker (the inputs change) and its model declines the new inputs; A, before hearing of it, made a
        /// ready summary of the old inputs. The declined one is of newer inputs, so it wins: A's describes old text.
        @Test func aDeclinedFromNewerInputsWins() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let old = try summary(on: t.a, t.r2, title: "Alpha notes")
            try write(old, on: t.a, t.r2)
            _ = try t.b.store.nameSpeaker(recordingID: t.r2, key: "S2", as: .newPerson(name: "Ana"), remember: false)
            let newer = try summary(on: t.b, t.r2, declined: true, model: "apple.small")
            #expect(newer.by.inputs != old.by.inputs)
            let declined = try write(newer, on: t.b, t.r2)
            await t.b.sync.syncNow()
            await t.a.sync.syncNow()
            await t.settleBoth()
            try await expectSummary(t, t.r2, declined, title: nil)
            for d in t.devices {
                let r = try #require(d.recording(t.r2))
                #expect(SummaryInputs.make(r).hash == newer.by.inputs, "\(d.name)")
                #expect(r.displayTitle == DisplayFormat.cardDate(r.createdAt), "\(d.name): no automatic title")
                #expect(try search("alpha", on: d).isEmpty, "\(d.name)")
            }
            expectConverged(t.devices)
        }
    }
}
