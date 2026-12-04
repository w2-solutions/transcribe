import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// People, share rules and received summaries in the `Library` zone (schema V9, `sharing.md` "Decisions: data"):
    /// two owner devices converge on them through ordinary sync; rules name people and targets by plain id, so a rule
    /// whose person has not arrived stays inactive and is never cleared; deletes go with the person; a build before V9
    /// drops the three types and the `"sharing.v9"` catch-up brings them once after the update; tag merges, here or by an
    /// older build, keep shares; and a received summary keeps the first copy that reached iCloud.
    @Suite("Sync: people and rules")
    @MainActor
    struct SyncSharePeopleTests {
        static let account = "account-1"
        static let sharingTypes: Set<SyncRecordType> = [.sharePerson, .shareRule, .receivedSummary]

        // MARK: Helpers

        /// The cloud's records of one type, by record name.
        func cloudRecords(_ cloud: FakeCloud, _ type: SyncRecordType) async -> [String: [String: SyncValue]] {
            await cloud.records(account: Self.account).filter { $0.key.hasPrefix("\(type.prefix).") }
        }

        func rules(_ d: FakeDevice) throws -> [ShareRule] { try d.store.shareRules() }

        func summary(_ d: FakeDevice, _ title: String) throws -> RecordingSummary {
            let by = RecordingSummary.Provenance(device: try #require(d.store.deviceRecordID), channel: d.channel,
                                                 provider: "apple", model: "apple.core3", inputs: "h1:1", promptVersion: 1,
                                                 madeAt: d.clock.date, how: .asked)
            return .ready(title: title, overview: "\(title).", method: .structured, by: by)
        }

        /// A tag on A with r1 in it, synced to B.
        func sharedTag(_ t: TwoDevices, name: String = "Clients") async throws -> UUID {
            let tag = try t.a.store.createTag(name: name, emoji: nil)
            try t.a.store.addTag(tag, toRecording: t.r1)
            await t.settleBoth()
            return tag
        }

        /// B updates to V9: its account row comes through the V8 → V9 upgrade without `"sharing.v9"`
        /// (`MigrationV9Tests`), then it starts again.
        func updateB(_ t: TwoDevices) async throws {
            t.b.sync.account.catchUpsDone = (t.b.sync.account.catchUpsDone ?? []).filter { $0 != SyncCoordinator.CatchUp.sharing }
            try t.b.context.save()
            await t.b.relaunch()
        }

        // MARK: Two owner devices

        @Test func twoOwnerDevicesConverge() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try await sharedTag(t)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            let priya = try t.a.store.createPerson(label: "Priya", senderName: "Liam W")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .transcript)
            try t.a.store.setShare(personID: sam, target: .recording(t.r2), level: .audio)
            try t.a.store.setShare(personID: priya, target: .recording(t.r1), level: .summary)
            await t.settleBoth()

            #expect(Set(try t.b.store.people().map(\.label)) == ["Sam", "Priya"])
            #expect(try t.b.store.person(priya).senderName == "Liam W")
            for d in t.devices {
                #expect(try d.store.effectiveShares(recordingID: t.r1) == [sam: .transcript, priya: .summary], "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r2) == [sam: .audio], "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .sharePerson).count == 2)
            #expect(await cloudRecords(t.cloud, .shareRule).count == 3)
            expectConverged(t.devices)

            // B renames Sam and raises Priya's share; A follows.
            try t.b.store.renamePerson(id: sam, label: "Samuel")
            try t.b.store.setShare(personID: priya, target: .recording(t.r1), level: .transcript)
            await t.settleBoth()
            #expect(try t.a.store.person(sam).label == "Samuel")
            #expect(try t.a.store.effectiveShares(recordingID: t.r1)[priya] == .transcript)
            expectConverged(t.devices)

            // Quiet: nothing more is sent.
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.settleBoth()
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
        }

        /// Two devices that share the same tag with the same person at once keep both rules: the higher level counts
        /// once on both. Not Shared on either deletes both everywhere.
        @Test func duplicateRulesCountOnce() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try await sharedTag(t)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            await t.settleBoth()
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .transcript)
            try t.b.store.setShare(personID: sam, target: .tag(tag), level: .summary)
            await t.settleBoth()
            for d in t.devices {
                #expect(try rules(d).count == 2, "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r1) == [sam: .transcript], "\(d.name)")
            }
            expectConverged(t.devices)

            try t.b.store.setShare(personID: sam, target: .tag(tag), level: nil)
            await t.settleBoth()
            for d in t.devices {
                #expect(try rules(d).isEmpty, "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r1) == [:], "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .shareRule).isEmpty)
        }

        /// Removing a person deletes their rules in the same save, so they leave every device and iCloud together.
        @Test func deletingAPersonDeletesTheirRulesEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try await sharedTag(t)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            let priya = try t.a.store.createPerson(label: "Priya", senderName: "Liam")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .transcript)
            try t.a.store.setShare(personID: sam, target: .recording(t.r2), level: .audio)
            try t.a.store.setShare(personID: priya, target: .tag(tag), level: .summary)
            await t.settleBoth()

            try t.b.store.deletePerson(id: sam)
            await t.settleBoth()
            for d in t.devices {
                #expect(try d.store.people().map(\.id) == [priya], "\(d.name)")
                #expect(try rules(d).map(\.personID) == [priya], "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r2) == [:], "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .sharePerson).count == 1)
            #expect(await cloudRecords(t.cloud, .shareRule).count == 1)
            expectConverged(t.devices)
        }

        // MARK: Plain ids

        /// A rule that arrives before its person (B's build drops person records) stays inactive and is kept as it is:
        /// with no link field, nothing expires it after the 7 days a link waits, so it is never sent back as null. Once
        /// the person arrives (the catch-up after B updates), it counts.
        @Test func aRuleWhosePersonIsMissingEightDaysNeverSendsNull() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try await sharedTag(t)
            await t.b.transport.dropRecordTypes([.sharePerson])
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .transcript)
            await t.settleBoth()
            let ruleRecords = await cloudRecords(t.cloud, .shareRule)
            let rule = try #require(try rules(t.b).first)
            #expect(rule.personID == sam && t.b.count(SharePerson.self) == 0)
            #expect(try t.b.store.activeShareRules().isEmpty && t.b.store.effectiveShares(recordingID: t.r1) == [:])

            // Eight days on, with fetches in between: the rule is untouched here and in iCloud, and nothing is sent.
            let sequence = await t.cloud.sequence(account: Self.account)
            t.a.clock.advance(8 * 86_400)
            await t.settleBoth()
            t.a.clock.advance(3_600)
            await t.settleBoth()
            #expect(rule.personID == sam && rule.targetID == tag && rule.levelRaw == ShareLevel.transcript.rawValue)
            #expect(t.b.pending == 0)
            #expect(await cloudRecords(t.cloud, .shareRule) == ruleRecords)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)

            // B updates: the catch-up brings the person, and the rule counts.
            try await updateB(t)
            await t.b.sync.start()
            #expect(try t.b.store.people().map(\.id) == [sam])
            #expect(try t.b.store.effectiveShares(recordingID: t.r1) == [sam: .transcript])
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
            expectConverged(t.devices)
        }

        // MARK: The catch-up after an update

        /// B runs a build before V9 (it drops the three types) while A writes people, rules and a received summary;
        /// B's tokens move past them. After the update the catch-up refetches the three types once, applies them, sends
        /// nothing and sets `"sharing.v9"`; a failure leaves the marker unset for the next start, and it never runs again.
        @Test func anOlderBuildPlusTheReplayBringsPeopleAndRulesOnce() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try await sharedTag(t)
            await t.b.transport.dropRecordTypes(Self.sharingTypes)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .summary)
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Theirs"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.settleBoth()
            #expect(t.b.count(SharePerson.self) == 0 && t.b.count(ShareRule.self) == 0 && t.b.count(ReceivedSummary.self) == 0)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)   // B joined fresh

            // A failed catch-up sets nothing and is not tried again in the same run.
            try await updateB(t)
            await t.b.transport.failNextRefetch()
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            #expect(t.b.sync.account.catchUpsDone?.contains(SyncCoordinator.CatchUp.sharing) == false)
            #expect(t.b.count(SharePerson.self) == 0)
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 1)

            // The next start: everything arrives once, nothing is sent, and the marker is set.
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == SyncCoordinator.sharingTypes.count)
            #expect(try t.b.store.people().map(\.id) == [sam])
            #expect(try t.b.store.effectiveShares(recordingID: t.r1) == [sam: .summary])
            #expect(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared) != nil)
            #expect(t.b.sync.account.catchUpsDone == SyncCoordinator.catchUps)
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
            expectConverged(t.devices)

            // Never again: not later in this run, nor after a relaunch.
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == SyncCoordinator.sharingTypes.count)
            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)
        }

        // MARK: Tag merges

        /// Two tags with the same name meet (made on two devices); the same-name repair merges the newer into the older
        /// and moves its rules: a person with rules on both gets the higher level, nobody loses a share, and both
        /// devices agree.
        @Test func retagMovesRulesKeepingTheHigherLevel() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let older = try await sharedTag(t, name: "Clients")
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            let priya = try t.a.store.createPerson(label: "Priya", senderName: "Liam")
            // A second "clients" tag, as one arriving from another device would be (the store itself never makes one).
            t.a.clock.advance(60)
            let newer = Folder(name: "clients", createdAt: t.a.clock.date)
            t.a.context.insert(newer)
            try t.a.context.save()
            try t.a.store.addTag(newer.id, toRecording: t.r2)
            try t.a.store.setShare(personID: sam, target: .tag(older), level: .summary)
            try t.a.store.setShare(personID: sam, target: .tag(newer.id), level: .audio)
            try t.a.store.setShare(personID: priya, target: .tag(newer.id), level: .transcript)

            _ = try InvariantRepair.run(t.a.store, touchedRecordings: [])
            try t.a.context.save()
            await t.settleBoth()
            for d in t.devices {
                #expect(d.count(Folder.self) == t.a.count(Folder.self), "\(d.name)")
                #expect((try? d.store.folder(newer.id)) == nil, "\(d.name)")
                #expect(try rules(d).allSatisfy { $0.target == .tag(older) }, "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r1) == [sam: .audio, priya: .transcript], "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r2) == [sam: .audio, priya: .transcript], "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// An older build (no rules) merges a same-name tag that holds a share into its older twin and deletes it. The
        /// rule's tag is gone on the V9 device, but its `tagNameKey` names the survivor: the share keeps working, the
        /// repair writes the survivor's id into the rule, and the rule stays put after that.
        @Test func anOlderBuildsSameNameMergeKeepsTheShare() async throws {
            let t = try await TwoDevices.make(syncB: false)
            defer { t.cleanup() }
            // B, still offline, made its own "clients" tag first; A makes "Clients" later and shares it.
            let older = try t.b.store.createTag(name: "clients", emoji: nil)
            t.a.clock.advance(60)
            let tag = try t.a.store.createTag(name: "Clients", emoji: nil)
            try t.a.store.addTag(tag, toRecording: t.r1)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .transcript)
            await t.a.sync.syncNow()

            // B runs a build without sharing: it merges A's tag into its own and knows nothing of the rule.
            await t.b.transport.dropRecordTypes(Self.sharingTypes)
            await t.b.sync.enable()
            await t.settleBoth()
            #expect((try? t.a.store.folder(tag)) == nil)
            #expect(t.a.recording(t.r1)?.tagIDSet == [older])
            let rule = try #require(try rules(t.a).first)
            #expect(rule.targetID == older && rule.tagNameKey == Folder.nameKey("clients"))
            #expect(try t.a.store.effectiveShares(recordingID: t.r1) == [sam: .transcript])
            let cloudRule = try #require(await cloudRecords(t.cloud, .shareRule).values.first)
            #expect(cloudRule["targetID"] == .string(older.uuidString))

            // Quiet afterwards.
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.settleBoth()
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
        }

        // MARK: Received summaries

        /// The recipient's own summary syncs to their other device; when both change it before either has seen the
        /// other's, the first to reach iCloud is kept on both.
        @Test func aReceivedSummarySyncsAndTheFirstInICloudIsKept() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            let first = try summary(t.a, "First")
            #expect(try t.a.store.writeReceivedSummary(first, ownerKey: owner, recordingID: shared, expected: nil))
            await t.settleBoth()
            let onB = try #require(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared))
            #expect(RecordingSummary.read(onB.summaryData) == .ready(first))
            let base = onB.summaryData

            // Both remake it; A's reaches iCloud first.
            let fromA = try summary(t.a, "From A"), fromB = try summary(t.b, "From B")
            #expect(try t.a.store.writeReceivedSummary(fromA, ownerKey: owner, recordingID: shared, expected: base))
            #expect(try t.b.store.writeReceivedSummary(fromB, ownerKey: owner, recordingID: shared, expected: base))
            await t.a.sync.syncNow()
            await t.settleBoth()
            for d in t.devices {
                let s = try #require(try d.store.receivedSummary(ownerKey: owner, recordingID: shared))
                #expect(RecordingSummary.read(s.summaryData) == .ready(fromA), "\(d.name)")
            }
            expectConverged(t.devices)
        }
    }
}
