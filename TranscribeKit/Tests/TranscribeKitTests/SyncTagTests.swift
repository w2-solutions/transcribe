import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Tags (schema V6) sync as the recording's `tags` group (`tagIDs`), with its legacy folder kept as the primary tag
    /// that builds before V6 (0.3.8) read and write. A tag is the synced `Folder` record. (`Testing.Tag` shadows the
    /// `Tag` alias here, so the tests say `Folder`.)
    @Suite("Sync: tags")
    @MainActor
    struct SyncTagTests {
        // MARK: Helpers

        /// Makes tags on `device` in the order given, a second apart, so the first is the oldest (the primary-tag
        /// tie-break and the same-name survivor).
        private func tags(_ names: [String], on device: FakeDevice) throws -> [UUID] {
            try names.map { name in
                let id = try device.store.createTag(name: name)
                device.clock.advance(1)
                return id
            }
        }

        private func recordName(_ id: UUID) -> String { SyncRecordID(type: .recording, entityID: id).recordName }

        /// The server's copy of a recording.
        private func server(_ t: TwoDevices, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: "account-1", recordName: recordName(id)))
        }

        /// A save by 0.3.8, which does not know `tagIDs`: the server's fields with `change` applied and the tag list
        /// left out, so the server keeps it (as CloudKit does: `FakeCloud.injectUpdate`).
        private func olderBuildSaves(_ t: TwoDevices, _ id: UUID, _ change: (inout [String: SyncValue]) -> Void) async throws {
            let record = try await server(t, id)
            var fields = record.fields
            fields.removeValue(forKey: "tagIDs")
            change(&fields)
            await t.cloud.injectUpdate(account: "account-1", SyncRecord(id: record.id, fields: fields))
        }

        private func expectTags(_ t: TwoDevices, _ id: UUID, _ expected: Set<UUID>, primary: UUID?,
                                sourceLocation: SourceLocation = #_sourceLocation) {
            for d in t.devices {
                let r = d.recording(id)
                #expect(r?.tagIDSet == expected, "\(d.name)", sourceLocation: sourceLocation)
                #expect(r?.folder?.id == primary, "\(d.name) primary", sourceLocation: sourceLocation)
            }
        }

        // MARK: Hashes and merge rules

        /// Every recording without written tags hashes exactly as before V6 (no `tags` group at all), whether the field
        /// is missing (an older build's record), null (never written here) or an empty list (an absent list as the
        /// codec decodes it). A written list, including "no tags", adds the group and changes nothing else.
        @Test func aRecordingWithoutWrittenTagsHashesAsBeforeTheField() {
            let v5: [String: SyncValue] = ["title": .string("Standup"), "isFavourite": .int(0), "folderID": .null, "sv": .int(1)]
            let before = SyncSchema.hashes(v5, type: .recording)
            #expect(before[SyncSchema.Group.tags] == nil)
            #expect(Set(before.keys) == ["meta", "title", "fav", "folder", "result"])
            for missing: SyncValue in [.null, .strings([])] {
                #expect(SyncSchema.hashes(v5.merging(["tagIDs": missing]) { $1 }, type: .recording) == before)
            }
            for written: SyncValue in [.strings([UUID().uuidString]), .strings([SyncSchema.noTagsMarker])] {
                let h = SyncSchema.hashes(v5.merging(["tagIDs": written]) { $1 }, type: .recording)
                #expect(h[SyncSchema.Group.tags] != nil)
                #expect(h.filter { $0.key != SyncSchema.Group.tags } == before)
            }
            #expect(SyncValue.tagList([]) == .strings([SyncSchema.noTagsMarker]))
        }

        @Test func bothSidesChangingTagsUnite() {
            let base = ["meta": "m", "title": "t", "fav": "f", "folder": "d0", "result": "r", "tags": "g0"]
            func decide(local: [String: String], server: [String: String]) -> MergePolicy.Action? {
                MergePolicy.decide(type: .recording, local: local, base: base, server: server)["tags"]
            }
            #expect(decide(local: base.merging(["tags": "g1"]) { $1 }, server: base.merging(["tags": "g2"]) { $1 }) == .union)
            #expect(decide(local: base.merging(["tags": "g1"]) { $1 }, server: base) == .keepLocal)
            #expect(decide(local: base, server: base.merging(["tags": "g2"]) { $1 }) == .takeServer)
            // A group missing on a side (never written there) merges as a value.
            var noTags = base
            noTags.removeValue(forKey: "tags")
            #expect(MergePolicy.decide(type: .recording, local: base, base: noTags, server: noTags)["tags"] == .keepLocal)
            #expect(MergePolicy.decide(type: .recording, local: noTags, base: noTags, server: base)["tags"] == .takeServer)
            #expect(MergePolicy.decide(type: .recording, local: noTags, base: noTags, server: noTags)["tags"] == .same)
            #expect(MergePolicy.decide(type: .recording, local: base.merging(["tags": "g1"]) { $1 }, base: [:],
                                       server: base)["tags"] == .union)   // never agreed: both sides count
        }

        // MARK: Two devices

        @Test func aTagReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Ideas"], on: t.a)
            try t.a.store.addTag(ids[0], toRecording: t.r1)
            try t.a.store.addTag(ids[1], toRecording: t.r1)
            let client = try t.a.store.addTag(named: "Client X", toRecording: t.r2)
            await t.settleBoth()
            expectTags(t, t.r1, [ids[0], ids[1]], primary: ids[0])
            expectTags(t, t.r2, [client], primary: client)
            #expect(Set(t.b.recording(t.r1)?.tags.map(\.name) ?? []) == ["Work", "Ideas"])
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids([ids[0], ids[1]]))
            #expect(try await server(t, t.r1).fields["folderID"] == .string(ids[0].uuidString))   // what 0.3.8 shows
            expectConverged(t.devices)
        }

        @Test func bothDevicesTaggingTheSameRecordingKeepBothTags() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home", "Ideas"], on: t.a)
            try t.a.store.addTag(ids[2], toRecording: t.r1)
            await t.settleBoth()
            // Before either hears of the other: A adds Work, B adds Home.
            try t.a.store.addTag(ids[0], toRecording: t.r1)
            try t.b.store.addTag(ids[1], toRecording: t.r1)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()   // meets A's save: the union
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[2])
            expectConverged(t.devices)
        }

        @Test func removingTheLastTagReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toRecording: t.r1)
            await t.settleBoth()
            expectTags(t, t.r1, [work], primary: work)
            try t.b.store.removeTag(work, fromRecording: t.r1)
            #expect(t.b.recording(t.r1)?.tagIDs == [])
            await t.settleBoth()
            expectTags(t, t.r1, [], primary: nil)
            #expect(t.a.recording(t.r1)?.tagIDs == [])
            let onServer = try await server(t, t.r1)
            #expect(onServer.fields["tagIDs"] == .strings([SyncSchema.noTagsMarker]))
            #expect(onServer.fields["folderID"] == .null)
            #expect(t.a.count(Folder.self) == 1)   // the tag itself stays
            expectConverged(t.devices)
        }

        /// A recording the other device never wrote tags for (nil, read from its folder) also takes the clear.
        @Test func removingAFolderTagFromAnUpgradedRecordingReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.move(recordingID: t.r1, toFolder: work)   // the legacy move: tagIDs stays nil
            await t.settleBoth()
            #expect(t.b.recording(t.r1)?.tagIDs == nil)
            expectTags(t, t.r1, [work], primary: work)
            try t.a.store.removeTag(work, fromRecording: t.r1)
            await t.settleBoth()
            expectTags(t, t.r1, [], primary: nil)
            expectConverged(t.devices)
        }

        @Test func deletingATagReachesTheOtherDeviceAndKeepsTheRecordings() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            try t.a.store.addTag(ids[0], toRecording: t.r2)
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[0])
            try t.b.store.deleteTag(id: ids[0])
            await t.settleBoth()
            expectTags(t, t.r1, [ids[1]], primary: ids[1])
            expectTags(t, t.r2, [], primary: nil)
            for d in t.devices {
                #expect(d.count(Recording.self) == 2, "\(d.name)")
                #expect(try d.context.fetch(FetchDescriptor<Folder>()).map(\.id) == [ids[1]], "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// A delete meeting a concurrent add of the same tag elsewhere: the device that added it strips it when the
        /// delete arrives, and the stripped list reaches the device that deleted it.
        @Test func aTagDeletedWhileTheOtherDeviceAddsItIsGoneEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.addTag(ids[1], toRecording: t.r1)
            await t.settleBoth()
            try t.a.store.deleteTag(id: ids[0])
            try t.b.store.addTag(ids[0], toRecording: t.r1)
            try t.b.store.addTag(ids[0], toRecording: t.r2)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()
            await t.settleBoth()
            expectTags(t, t.r1, [ids[1]], primary: ids[1])
            expectTags(t, t.r2, [], primary: nil)
            for d in t.devices { #expect(d.count(Folder.self) == 1, "\(d.name)") }
            expectConverged(t.devices)
        }

        @Test func renamingATagReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toRecording: t.r1)
            await t.settleBoth()
            try t.b.store.renameTag(id: work, name: "Client Work")
            await t.settleBoth()
            for d in t.devices { #expect(d.recording(t.r1)?.tags.map(\.name) == ["Client Work"], "\(d.name)") }
            expectConverged(t.devices)
        }

        /// The same name made on both devices before they meet: the repair merges the tags into the oldest on every
        /// device, and every written list swaps the loser for the survivor.
        @Test func sameNameTagsMergeAndListsFollowTheSurvivor() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let older = try tags(["Work"], on: t.a)[0]
            let newer = try tags(["work ", "Ideas"], on: t.b)
            try t.a.store.addTag(older, toRecording: t.r1)
            try t.b.store.setTags(recordingID: t.r2, tagIDs: Set(newer))   // primary: "work " (the older of the two)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()
            await t.settleBoth()
            expectTags(t, t.r1, [older], primary: older)
            expectTags(t, t.r2, [older, newer[1]], primary: older)
            for d in t.devices {
                #expect(Set(try d.context.fetch(FetchDescriptor<Folder>()).map(\.id)) == [older, newer[1]], "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// Renaming a tag onto another tag's name on one device merges them there; the other device gets the delete and
        /// the rewritten lists.
        @Test func aRenameOntoATakenNameConverges() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.addTag(ids[0], toRecording: t.r1)
            try t.a.store.setTags(recordingID: t.r2, tagIDs: Set(ids))
            await t.settleBoth()
            try t.b.store.renameTag(id: ids[1], name: "work")
            await t.settleBoth()
            expectTags(t, t.r1, [ids[0]], primary: ids[0])
            expectTags(t, t.r2, [ids[0]], primary: ids[0])
            for d in t.devices { #expect(try d.context.fetch(FetchDescriptor<Folder>()).map(\.name) == ["Work"], "\(d.name)") }
            expectConverged(t.devices)
        }

        // MARK: Older builds (0.3.8, before tags)

        /// 0.3.8 re-saving a recording (a new title) never sends `tagIDs`, so the server keeps the list and no device
        /// loses a tag; the title arrives.
        @Test func anOlderBuildResavingTheRecordingNeverClearsItsTags() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.settleBoth()
            try await olderBuildSaves(t, t.r1) { $0["title"] = .string("From 0.3.8") }
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[0])
            for d in t.devices { #expect(d.recording(t.r1)?.title == "From 0.3.8", "\(d.name)") }
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids(ids))
            expectConverged(t.devices)
        }

        /// A record without the field at all (0.3.8 creating it from scratch, as after re-joining) is unknown, never a
        /// clear: a device that holds the list keeps it and sends it back.
        @Test func aRecordWithoutTheFieldNeverClearsAKnownList() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.settleBoth()
            let record = try await server(t, t.r1)
            var fields = record.fields
            fields.removeValue(forKey: "tagIDs")
            fields["title"] = .string("Re-created")
            await t.cloud.inject(account: "account-1", SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[0])
            for d in t.devices { #expect(d.recording(t.r1)?.title == "Re-created", "\(d.name)") }
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids(ids))
            expectConverged(t.devices)
        }

        /// 0.3.8's "Move to folder" changes only the primary tag it sees: V6 replaces the previous primary with the new
        /// folder and keeps the other tags; its "No folder" removes only the primary.
        @Test func anOlderBuildsFolderMoveReplacesOnlyThePrimaryTag() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home", "Ideas"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: [ids[0], ids[1]])
            await t.settleBoth()
            expectTags(t, t.r1, [ids[0], ids[1]], primary: ids[0])

            try await olderBuildSaves(t, t.r1) { $0["folderID"] = .string(ids[2].uuidString) }
            await t.settleBoth()
            expectTags(t, t.r1, [ids[1], ids[2]], primary: ids[2])
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids([ids[1], ids[2]]))
            expectConverged(t.devices)

            try await olderBuildSaves(t, t.r1) { $0["folderID"] = .null }
            await t.settleBoth()
            #expect(t.a.recording(t.r1)?.tagIDSet == [ids[1]])
            for d in t.devices { #expect(d.recording(t.r1)?.tagIDSet == [ids[1]], "\(d.name)") }
            expectConverged(t.devices)
        }

        /// 0.3.8 deleting a folder: it clears that folder on its recordings; V6 removes the tag everywhere.
        @Test func anOlderBuildDeletingAFolderRemovesTheTag() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.settleBoth()
            try await olderBuildSaves(t, t.r1) { $0["folderID"] = .null }
            await t.cloud.injectDelete(account: "account-1", SyncRecordID(type: .folder, entityID: ids[0]))
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.tagIDSet == [ids[1]], "\(d.name)")
                #expect(d.count(Folder.self) == 1, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// A device that fetched the recording while it was on 0.3.8 holds nil after its upgrade, with a base that agrees
        /// (no `tags` group), and shows only the primary tag. Its edits of other fields never clear the server's list
        /// (nil is never sent), and it takes the full list when it fetches the record again (here from the change feed,
        /// which in `FakeCloud` returns a device's own saves; on CloudKit when the record next changes elsewhere).
        @Test func aStaleUpgradedDeviceNeverClearsTheListAndCatchesUpOnTheNextChange() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setTags(recordingID: t.r1, tagIDs: Set(ids))
            await t.settleBoth()
            // B as if it had fetched r1 on 0.3.8 and then upgraded.
            let r = try #require(t.b.recording(t.r1))
            r.tagIDs = nil
            let row = try #require(t.b.stateRow(SyncRecordID(type: .recording, entityID: t.r1)))
            row.baseHashes = RecordProjector.hashes(.recording(r))
            try t.b.context.save()
            #expect(t.b.pending == 0)
            #expect(r.tagIDSet == [ids[0]])   // the primary only
            try t.b.store.rename(id: t.r1, title: "Edited on B")
            await t.b.sync.syncNow()
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids(ids))
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[0])
            for d in t.devices { #expect(d.recording(t.r1)?.title == "Edited on B", "\(d.name)") }
            expectConverged(t.devices)
        }

        // MARK: Switch, joins and missing tags

        /// Tags added on a device with sync off unite with the tags added elsewhere meanwhile once it is on again.
        @Test func tagsAddedWhileSyncIsOffUniteWhenItIsOnAgain() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            await t.settleBoth()
            try await t.b.sync.disable(removeCloudCopy: false)
            try t.b.store.addTag(ids[1], toRecording: t.r1)
            let offline = try t.b.store.addTag(named: "Offline", toRecording: t.r2)
            try t.a.store.addTag(ids[0], toRecording: t.r1)
            await t.a.sync.syncNow()
            await t.b.sync.enable()   // B's save meets A's: the tags unite, and B (saving now) keeps its primary
            await t.settleBoth()
            expectTags(t, t.r1, Set(ids), primary: ids[1])
            expectTags(t, t.r2, [offline], primary: offline)
            expectConverged(t.devices)
        }

        /// A device that joins with its own tags (never agreed with the server) keeps them and the server's.
        @Test func aDeviceJoiningLaterKeepsItsOwnTagsAndTheServers() async throws {
            let t = try await TwoDevices.make(syncB: false)
            defer { t.cleanup() }
            let mine = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(mine, toRecording: t.r1)
            await t.a.sync.syncNow()
            let bOwn = try t.b.record([SyncVoices.stranger(40)])
            let home = try t.b.store.addTag(named: "Home", toRecording: bOwn)
            await t.b.sync.enable()
            await t.settleBoth()
            expectTags(t, t.r1, [mine], primary: mine)
            expectTags(t, bOwn, [home], primary: home)
            expectConverged(t.devices)
        }

        /// A tag id whose tag never arrives (deleted while another device's list still named it, by a device that never
        /// syncs again) is kept and noted, then dropped from the list after `unresolvedLinkLifetime`, like a link.
        @Test func aTagThatNeverArrivesIsDroppedAfterTheLinkLifetime() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toRecording: t.r1)
            await t.settleBoth()
            let ghost = UUID()
            let record = try await server(t, t.r1)
            var fields = record.fields
            fields["tagIDs"] = .uuids([work, ghost])
            await t.cloud.injectUpdate(account: "account-1", SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.tagIDSet == [work, ghost], "\(d.name)")
                #expect(d.recording(t.r1)?.tags.map(\.id) == [work], "\(d.name)")   // shown without it
                let row = d.stateRow(SyncRecordID(type: .recording, entityID: t.r1))
                #expect(row?.unresolvedLinks[LibraryStore.missingTagsKey] == ghost.uuidString, "\(d.name)")
            }
            t.a.clock.advance(RemoteApplier.unresolvedLinkLifetime + 60)
            await t.settleBoth()
            await t.settleBoth()
            expectTags(t, t.r1, [work], primary: work)
            for d in t.devices {
                #expect(d.stateRow(SyncRecordID(type: .recording, entityID: t.r1))?.unresolvedLinks.isEmpty == true, "\(d.name)")
            }
            #expect(try await server(t, t.r1).fields["tagIDs"] == .uuids([work]))
            expectConverged(t.devices)
        }

        /// A list naming a tag whose record arrives later: the id is kept (and shown once the tag is here), and nothing
        /// is re-sent for it.
        @Test func aTagArrivingAfterTheListResolves() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let late = Folder(name: "Late", createdAt: t.a.clock.date)
            let record = try await server(t, t.r1)
            var fields = record.fields
            fields["tagIDs"] = .uuids([late.id])
            fields["folderID"] = .string(late.id.uuidString)
            await t.cloud.injectUpdate(account: "account-1", SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.tagIDSet == [late.id], "\(d.name)")
                #expect(d.recording(t.r1)?.tags.isEmpty == true, "\(d.name)")
            }
            let before = await t.cloud.sequence(account: "account-1")
            await t.cloud.inject(account: "account-1", RecordProjector.record(.folder(late)))
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.tags.map(\.name) == ["Late"], "\(d.name)")
                #expect(d.recording(t.r1)?.folder?.id == late.id, "\(d.name)")
                #expect(d.stateRow(SyncRecordID(type: .recording, entityID: t.r1))?.unresolvedLinks.isEmpty == true, "\(d.name)")
            }
            #expect(await t.cloud.sequence(account: "account-1") == before + 1)   // only the injected tag
            expectConverged(t.devices)
        }
    }
}
