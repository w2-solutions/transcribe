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
            // In any order: "sharing.v9" is done after "devices.v10" here (`updateB` takes out only the sharing marker).
            #expect(Set(t.b.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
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

        /// The partial case: people arrive, then the rules (or the received summaries) fail to refetch. The marker is
        /// not set (B's tokens moved past those records while it ran the older build, so nothing else would bring them),
        /// the run does not try again, and the next start refetches all three, applies what was missing and sends
        /// nothing (review 2026-12-04).
        @Test(arguments: [SyncRecordType.shareRule, .receivedSummary])
        func aCatchUpThatFailsAfterPeopleArrivedRunsWholeAtTheNextStart(failing: SyncRecordType) async throws {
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

            try await updateB(t)
            await t.b.transport.failNextRefetch(of: failing)
            await t.b.sync.start()
            let tried = try #require(SyncCoordinator.sharingTypes.firstIndex(of: failing)) + 1
            #expect(await t.b.transport.refetchCount == tried)
            #expect(t.b.sync.account.catchUpsDone?.contains(SyncCoordinator.CatchUp.sharing) == false)
            #expect(try t.b.store.people().map(\.id) == [sam], "people were refetched before the failure")
            #expect(t.b.count(ReceivedSummary.self) == 0)
            if failing == .shareRule { #expect(t.b.count(ShareRule.self) == 0) }
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == tried, "not tried again in the same run")

            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == SyncCoordinator.sharingTypes.count)
            #expect(try t.b.store.people().map(\.id) == [sam])
            #expect(try t.b.store.effectiveShares(recordingID: t.r1) == [sam: .summary])
            #expect(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared) != nil)
            // In any order: "sharing.v9" is done after "devices.v10" here (`updateB` takes out only the sharing marker).
            #expect(Set(t.b.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)
            expectConverged(t.devices)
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

        /// An older build (no rules) merges a same-name tag that holds a share into its older twin and deletes it. When
        /// that delete reaches the V9 device holding the rule, the survivor is there (a fetch applies it before the
        /// delete), so the rule moves onto it (`settleShareRules(ofRemovedTag:)`): the share keeps working, the move
        /// syncs, and the rule stays put after that.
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

        /// B deletes a tag before A's new rule on it has reached B, so B's delete finds no rule. A, holding the rule,
        /// deletes it when B's delete arrives (no older tag of that name is a merge survivor), and that delete removes
        /// the copy B fetched meanwhile. Weeks later a tag older than the rule is renamed to the deleted tag's name: it
        /// shares nothing, on either device (review 2026-12-04; the name-key fallback that would have revived the rule
        /// and shared that tag's recordings at the audio level is gone).
        @Test func aNewTagWithALeftOverRulesNameSharesNothing() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let oldClients = try t.a.store.createTag(name: "Old clients", emoji: nil)
            try t.a.store.addTag(oldClients, toRecording: t.r2)
            t.a.clock.advance(30 * 86_400)
            let tag = try await sharedTag(t)
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            try t.a.store.setShare(personID: sam, target: .tag(tag), level: .audio)
            await t.a.sync.syncNow()
            #expect(await cloudRecords(t.cloud, .shareRule).count == 1)

            try t.b.store.deleteTag(id: tag)
            await t.b.sync.syncNow()   // fetches A's rule after its own delete of the tag: left behind on B
            #expect(try rules(t.b).count == 1 && t.b.store.activeShareRules().isEmpty)
            await t.settleBoth()
            for d in t.devices {
                #expect(try rules(d).isEmpty, "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .shareRule).isEmpty)

            t.a.clock.advance(14 * 86_400)
            try t.a.store.renameTag(id: oldClients, name: "Clients")
            await t.settleBoth()
            for d in t.devices {
                #expect(try Folder.nameKey(d.store.folder(oldClients).name) == Folder.nameKey("Clients"), "\(d.name)")
                #expect(try rules(d).isEmpty, "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r1) == [:], "\(d.name)")
                #expect(try d.store.effectiveShares(recordingID: t.r2) == [:], "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .shareRule).isEmpty)
            expectConverged(t.devices)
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

        // MARK: Received summaries: derived ids

        func receivedID(_ owner: String, _ recording: UUID) -> SyncRecordID {
            SyncRecordID(type: .receivedSummary, entityID: ReceivedSummaryID.id(ownerKey: owner, recordingID: recording))
        }

        /// A received summary the server acknowledged sends its delete when it is removed, and it leaves every device.
        @Test func removingAnAcknowledgedReceivedSummaryDeletesItEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Mine"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.settleBoth()
            #expect(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared) != nil)
            try t.b.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
            await t.settleBoth()
            for d in t.devices {
                #expect(try d.store.receivedSummary(ownerKey: owner, recordingID: shared) == nil, "\(d.name)")
                #expect(d.stateRow(receivedID(owner, shared)) == nil, "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)
        }

        /// A received summary the server never acknowledged from this device only loses its state row when it is
        /// removed (`ChangeDetector.markMissing`): its derived name may be another device's record, which a delete would
        /// remove. B's summary of (owner, R) is in iCloud; C, which has not fetched it, makes its own and removes it
        /// before sending. Nothing is sent and B keeps its summary (review 2026-12-04).
        @Test func removingAReceivedSummaryTheServerNeverAcknowledgedSendsNothing() async throws {
            let (t, c) = try await TwoDevices.makeWithSecondMac()
            defer { t.cleanup(); c.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            let theirs = try summary(t.b, "B's")
            #expect(try t.b.store.writeReceivedSummary(theirs, ownerKey: owner, recordingID: shared, expected: nil))
            await t.b.sync.syncNow()
            let id = receivedID(owner, shared)

            #expect(try c.store.writeReceivedSummary(try summary(c, "C's"), ownerKey: owner, recordingID: shared,
                                                     expected: nil))
            await c.sync.flushAndEnqueue()
            #expect(await c.transport.pendingCount == 1)
            try c.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
            await c.sync.flushAndEnqueue()
            #expect(c.stateRow(id) == nil)
            #expect(await c.transport.pendingCount == 1, "the save queued before the removal is still listed")
            #expect(c.sync.provide(id) == nil)

            let sequence = await t.cloud.sequence(account: Self.account)
            try await c.transport.sendChanges()
            #expect(await c.transport.pendingCount == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence, "nothing was sent")
            #expect(await cloudRecords(t.cloud, .receivedSummary).count == 1)
            await settle([t.a, t.b, c])
            let kept = try #require(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared))
            #expect(RecordingSummary.read(kept.summaryData) == .ready(theirs))
            expectConverged([t.a, t.b, c])
        }

        /// The share is withdrawn and both devices remove the summary; B's delete goes through, A's is still pending (A
        /// was suspended). The recording is shared again and B makes a new summary under the same derived id. When A
        /// comes back it fetches B's summary first: the record is not the one A deleted (it differs from what A last
        /// agreed with), so A drops its delete, takes it out of the transport and keeps B's summary. A's round sends
        /// nothing: iCloud keeps B's record untouched and B never loses its summary (review 2026-12-04). (A delete the
        /// engine sends before that fetch still goes: `sharing.md` "Known gaps".)
        @Test func aPendingDeleteNeverRemovesASummaryRemadeOnTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Old"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.settleBoth()

            try t.b.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
            await t.b.sync.syncNow()
            #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)
            try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
            await t.a.sync.flushAndEnqueue()
            #expect(t.a.stateRow(receivedID(owner, shared))?.pending == .delete)

            let remade = try summary(t.b, "Remade")
            #expect(try t.b.store.writeReceivedSummary(remade, ownerKey: owner, recordingID: shared, expected: nil))
            await t.b.sync.syncNow()
            let onServer = await cloudRecords(t.cloud, .receivedSummary)
            #expect(onServer.count == 1)
            #expect(await t.a.transport.pendingCount == 1, "A's delete is queued")

            let sequence = await t.cloud.sequence(account: Self.account)
            await t.a.sync.syncNow()
            try await t.a.transport.sendChanges()   // what is still listed (the skipped save) goes nowhere
            #expect(await t.a.transport.pendingCount == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence, "A sent nothing")
            #expect(await cloudRecords(t.cloud, .receivedSummary) == onServer)
            #expect(t.a.stateRow(receivedID(owner, shared))?.pending == SyncPending.none)
            await t.b.sync.syncNow()
            #expect(RecordingSummary.read(try t.b.store.receivedSummary(ownerKey: owner, recordingID: shared)?.summaryData)
                    == .ready(remade))

            await t.settleBoth()
            for d in t.devices {
                let s = try #require(try d.store.receivedSummary(ownerKey: owner, recordingID: shared), "\(d.name)")
                #expect(RecordingSummary.read(s.summaryData) == .ready(remade), "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .receivedSummary).count == 1)
            expectConverged(t.devices)
        }

        /// Rule 3's negative case: a delete still due on A (queued, or not marked because sync was off) meets a fetched
        /// copy that is the one A last agreed with (a refetch: the `"sharing.v9"` catch-up again, or an expired token).
        /// That copy is the summary A deleted, so the delete wins and goes out: the summary leaves both devices and
        /// iCloud, and no state row is left (review 2026-12-04).
        @Test(arguments: [false, true])
        func aDeleteDueWinsOverAnUnchangedCopy(syncWasOff: Bool) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Mine"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.settleBoth()
            let id = receivedID(owner, shared)
            #expect(t.a.stateRow(id)?.systemFields != nil && t.b.stateRow(id)?.systemFields != nil)

            if syncWasOff {
                try await t.a.sync.disable(removeCloudCopy: false)
                try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                #expect(t.a.stateRow(id)?.pending == SyncPending.none, "not marked")
                t.a.sync.account.catchUpsDone = (t.a.sync.account.catchUpsDone ?? []).filter { $0 != SyncCoordinator.CatchUp.sharing }
                try t.a.context.save()
                let refetches = await t.a.transport.refetchCount
                await t.a.sync.enable()
                #expect(await t.a.transport.refetchCount > refetches, "the catch-up fetched the unchanged copy")
            } else {
                try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                await t.a.sync.flushAndEnqueue()
                #expect(t.a.stateRow(id)?.pending == .delete)
                try await t.a.transport.refetchAll(.receivedSummary)
                #expect(t.a.stateRow(id)?.pending == .delete, "the unchanged copy did not take the delete back")
            }
            await t.settleBoth()
            for d in t.devices {
                #expect(try d.store.receivedSummary(ownerKey: owner, recordingID: shared) == nil, "\(d.name)")
                #expect(d.stateRow(id) == nil, "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)
            expectConverged(t.devices)
        }

        /// `remadeElsewhere` only for a received summary whose server copy differs from a non-empty base.
        @Test func remadeElsewhereNeedsABaseThatDiffers() {
            let id = receivedID(String(repeating: "ab", count: 32), UUID())
            let row = SyncRecordState(recordName: id.recordName, type: .receivedSummary, entityID: id.entityID,
                                      now: Seeds.Dates.d)
            let base = ["body": "h1"]
            #expect(!RemoteApplier.remadeElsewhere(id, row: row, server: base), "no base: delete wins")
            row.baseHashes = base
            #expect(!RemoteApplier.remadeElsewhere(id, row: row, server: base), "the copy this device agreed with")
            #expect(RemoteApplier.remadeElsewhere(id, row: row, server: ["body": "h2"]))
            let word = SyncRecordID(type: .dictationWord, entityID: id.entityID)
            #expect(!RemoteApplier.remadeElsewhere(word, row: row, server: ["body": "h2"]), "another type")
        }

        /// The share is withdrawn while A has sync off (keeping the iCloud copy), so A's delete of the summary is never
        /// marked; the recording is shared again and A makes a new summary. That is never refused for as long as sync
        /// stays off (review 2026-12-04): the row keeps its system fields, so the new summary is an edit of the old
        /// record. Turned on again, A sends it over the old record when B left it (B never saw it go), or as new when
        /// B's delete already removed it, whether that delete arrives by fetch or as `unknownItem` on A's save. Either
        /// way it reaches iCloud and B, and nothing old comes back.
        @Test(arguments: [0, 1, 2])
        func aSummaryMadeOverAnUnmarkedDeleteGoesOut(otherDevice: Int) async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Old"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.settleBoth()
            let id = receivedID(owner, shared)
            let fresh = try summary(t.a, "New")

            if otherDevice == 2 {
                // Sync runs; the delete and the new summary land before the flush, and B's delete reaches iCloud
                // before A sends: A's save meets `unknownItem`.
                try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                #expect(try t.a.store.writeReceivedSummary(fresh, ownerKey: owner, recordingID: shared, expected: nil))
                try t.b.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                await t.b.sync.syncNow()
                #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)
                await t.a.sync.flushAndEnqueue()
                #expect(t.a.stateRow(id)?.pending == .save && t.a.stateRow(id)?.systemFields != nil)
                try await t.a.transport.sendChanges()   // unknownItem, then sent again as new in the same send
                #expect(try t.a.store.receivedSummary(ownerKey: owner, recordingID: shared) != nil)
                #expect(await cloudRecords(t.cloud, .receivedSummary).count == 1)
            } else {
                try await t.a.sync.disable(removeCloudCopy: false)
                try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                #expect(!t.a.store.receivedSummaryDeletePending(ownerKey: owner, recordingID: shared))
                #expect(try t.a.store.writeReceivedSummary(fresh, ownerKey: owner, recordingID: shared, expected: nil))
                #expect(t.a.stateRow(id)?.systemFields != nil, "an edit of the old record")
                if otherDevice == 1 {
                    try t.b.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
                    await t.b.sync.syncNow()
                    #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)
                }
                await t.a.sync.enable()
            }
            await t.settleBoth()
            for d in t.devices {
                let s = try #require(try d.store.receivedSummary(ownerKey: owner, recordingID: shared), "\(d.name)")
                #expect(RecordingSummary.read(s.summaryData) == .ready(fresh), "\(d.name)")
            }
            let records = await cloudRecords(t.cloud, .receivedSummary)
            #expect(records.count == 1)
            #expect(records.values.first?["summary"]?.bytesValue.flatMap(RecordingSummary.read) == .ready(fresh))
            expectConverged(t.devices)
        }

        /// The other order: B was away and never fetched A's summary; A removed it with the withdrawal and its delete
        /// went through. After the new share, B makes its own summary and then fetches A's older delete under the same
        /// derived name. B's summary was never acknowledged by the server, so the delete was not about it: B keeps it
        /// and sends it as new (`RemoteApplier.applyDeletion`, review 2026-12-04).
        @Test func aLateDeleteNeverRemovesASummaryMadeHereAndNotYetSent() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let owner = String(repeating: "ab", count: 32), shared = UUID()
            #expect(try t.a.store.writeReceivedSummary(try summary(t.a, "Old"), ownerKey: owner, recordingID: shared,
                                                       expected: nil))
            await t.a.sync.syncNow()
            try t.a.store.deleteReceivedSummary(ownerKey: owner, recordingID: shared)
            await t.a.sync.syncNow()
            #expect(await cloudRecords(t.cloud, .receivedSummary).isEmpty)

            let mine = try summary(t.b, "Mine")
            #expect(try t.b.store.writeReceivedSummary(mine, ownerKey: owner, recordingID: shared, expected: nil))
            await t.b.sync.syncNow()   // its row has no system fields when the delete arrives
            await t.settleBoth()
            for d in t.devices {
                let s = try #require(try d.store.receivedSummary(ownerKey: owner, recordingID: shared), "\(d.name)")
                #expect(RecordingSummary.read(s.summaryData) == .ready(mine), "\(d.name)")
            }
            #expect(await cloudRecords(t.cloud, .receivedSummary).count == 1)
            expectConverged(t.devices)
        }
    }
}
