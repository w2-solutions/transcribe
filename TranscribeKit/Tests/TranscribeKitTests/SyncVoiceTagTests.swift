import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Tags on saved voices (schema V11, `voice-tags.md`) sync as the voice's `tags` group (`tagIDs`), with the wire
    /// and merge rules of a recording's list (`schema-v6.md`): nil is unknown and never sent, the last tag removed is
    /// the marker, both sides' changes unite, a record without the field never clears a list, a first tag edit on a
    /// record agreed without the group goes out as a create, and the `"profiles.v11"` catch-up brings the lists a V10
    /// build dropped. (`Testing.Tag` shadows the `Tag` alias here, so the tests say `Folder`.)
    @Suite("Sync: tags on voices")
    @MainActor
    struct SyncVoiceTagTests {
        static let account = "account-1"

        // MARK: Helpers

        /// Makes tags on `device` in the order given, a second apart, so the first is the oldest.
        private func tags(_ names: [String], on device: FakeDevice) throws -> [UUID] {
            try names.map { name in
                let id = try device.store.createTag(name: name)
                device.clock.advance(1)
                return id
            }
        }

        private func recordName(_ id: UUID) -> String { SyncRecordID(type: .profile, entityID: id).recordName }

        /// The server's copy of a voice.
        private func server(_ t: TwoDevices, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: Self.account, recordName: recordName(id)))
        }

        /// The list as V11 sends it: sorted, or the marker.
        private func wire(_ ids: [UUID]) -> SyncValue { SyncValue.tagList(ids) }

        private func voice(_ d: FakeDevice, _ id: UUID) -> VoiceProfile? {
            (try? d.context.fetch(FetchDescriptor<VoiceProfile>()))?.first { $0.id == id }
        }

        private func expectVoiceTags(_ t: TwoDevices, _ id: UUID, _ expected: Set<UUID>,
                                     sourceLocation: SourceLocation = #_sourceLocation) {
            for d in t.devices {
                #expect(voice(d, id)?.tagIDSet == expected, "\(d.name)", sourceLocation: sourceLocation)
            }
        }

        /// As if `device` had fetched the voice on 0.7.0 (V10) and then upgraded: no list, and a base that agrees.
        private func makeStale(_ device: FakeDevice, _ id: UUID) throws {
            let p = try #require(voice(device, id))
            p.tagIDs = nil
            let row = try #require(device.stateRow(SyncRecordID(type: .profile, entityID: id)))
            row.baseHashes = RecordProjector.hashes(.profile(p))
            try device.context.save()
            #expect(device.pending == 0)
        }

        // MARK: Hashes and merge rules

        /// A voice without written tags hashes exactly as a V10 build agreed (no `tags` group), whether the field is
        /// missing, null or an empty list; a written list, the marker included, adds the group and changes nothing else.
        @Test func aVoiceWithoutWrittenTagsHashesAsBeforeTheField() {
            let v10: [String: SyncValue] = ["name": .string("Karan"), "namedAt": .dateMillis(1), "isMe": .int(0),
                                            "autoLabel": .int(1), "colourSlot": .int(1), "createdAt": .dateMillis(1),
                                            "embeddingModelKey": .string("m"), "sv": .int(1)]
            let before = SyncSchema.hashes(v10, type: .profile)
            #expect(Set(before.keys) == ["name", "me", "auto", "colour", "meta", "model"])
            for missing: SyncValue in [.null, .strings([])] {
                #expect(SyncSchema.hashes(v10.merging(["tagIDs": missing]) { $1 }, type: .profile) == before)
            }
            for written: SyncValue in [.strings([UUID().uuidString]), .strings([SyncSchema.noTagsMarker])] {
                let h = SyncSchema.hashes(v10.merging(["tagIDs": written]) { $1 }, type: .profile)
                #expect(h[SyncSchema.Group.tags] != nil)
                #expect(h.filter { $0.key != SyncSchema.Group.tags } == before)
            }
            // A voice's list has no primary: sorted, whatever order it was written in.
            let a = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
            let b = UUID(uuidString: "00000000-0000-4000-8000-00000000000B")!
            #expect(SyncValue.tagList([b, a]) == .strings([a.uuidString, b.uuidString]))
            #expect(SyncSchema.addedFields(.profile) == ["tagIDs", "contactKeys"])   // V12 adds the contact's keys
        }

        @Test func bothSidesChangingAVoicesTagsUnite() {
            let base = ["name": "n", "me": "m", "auto": "a", "colour": "c", "meta": "t", "model": "k", "tags": "g0"]
            func decide(local: [String: String], server: [String: String], base: [String: String] = base) -> MergePolicy.Action? {
                MergePolicy.decide(type: .profile, local: local, base: base, server: server)["tags"]
            }
            #expect(decide(local: base.merging(["tags": "g1"]) { $1 }, server: base.merging(["tags": "g2"]) { $1 }) == .union)
            #expect(decide(local: base.merging(["tags": "g1"]) { $1 }, server: base) == .keepLocal)
            #expect(decide(local: base, server: base.merging(["tags": "g2"]) { $1 }) == .takeServer)
            var noTags = base
            noTags.removeValue(forKey: "tags")
            #expect(decide(local: base, server: noTags, base: noTags) == .keepLocal)
            #expect(decide(local: noTags, server: base, base: noTags) == .takeServer)
            #expect(decide(local: noTags, server: noTags, base: noTags) == .same)
            #expect(decide(local: base.merging(["tags": "g1"]) { $1 }, server: base, base: [:]) == .union)
        }

        /// A voice's first written list on a record agreed without the `tags` group goes out as a create; later
        /// edits, and a voice never agreed with the server, go as usual.
        @Test func aVoicesFirstTagListForcesACreate() {
            let row = SyncRecordState(recordName: "vp.x", type: .profile, entityID: UUID(), now: Date())
            row.systemFields = Data("fields".utf8)
            let noTags = ["name": "n", "me": "m", "auto": "a", "colour": "c", "meta": "t", "model": "k"]
            row.baseHashes = noTags
            #expect(SyncCoordinator.forcesCreate(type: .profile, row: row, sending: noTags.merging(["tags": "g"]) { $1 }))
            #expect(!SyncCoordinator.forcesCreate(type: .profile, row: row, sending: noTags.merging(["name": "x"]) { $1 }))
            row.baseHashes = noTags.merging(["tags": "g0"]) { $1 }
            #expect(!SyncCoordinator.forcesCreate(type: .profile, row: row, sending: noTags.merging(["tags": "g"]) { $1 }))
            row.baseHashes = noTags
            row.systemFields = nil
            #expect(!SyncCoordinator.forcesCreate(type: .profile, row: row, sending: noTags.merging(["tags": "g"]) { $1 }))
            // Never for another type's `tags` group but a recording's.
            row.systemFields = Data("fields".utf8)
            #expect(!SyncCoordinator.forcesCreate(type: .sample, row: row, sending: noTags.merging(["tags": "g"]) { $1 }))
        }

        // MARK: Two devices

        @Test func aVoiceTagReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Ideas"], on: t.a)
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: Set(ids))
            let family = try t.a.store.addTag(named: "Family", emoji: "🏡", toVoice: t.liam)
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            expectVoiceTags(t, t.liam, [family])
            let index = try t.b.store.tagIndex()
            #expect(voice(t.b, t.liam)?.tags(resolvingIn: index).map(\.name) == ["🏡 Family"])
            #expect(try await server(t, t.karan).fields["tagIDs"] == wire(ids))
            // Recordings are untouched.
            #expect(t.b.recording(t.r1)?.tagIDSet.isEmpty == true)
            expectConverged(t.devices)
        }

        @Test func bothDevicesTaggingTheSameVoiceKeepBothTags() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home", "Ideas"], on: t.a)
            try t.a.store.addTag(ids[2], toVoice: t.karan)
            await t.settleBoth()
            try t.a.store.addTag(ids[0], toVoice: t.karan)
            try t.b.store.addTag(ids[1], toVoice: t.karan)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()   // meets A's save: the union
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            expectConverged(t.devices)
        }

        @Test func removingAVoicesLastTagReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toVoice: t.karan)
            await t.settleBoth()
            expectVoiceTags(t, t.karan, [work])
            try t.b.store.removeTag(work, fromVoice: t.karan)
            await t.settleBoth()
            for d in t.devices { #expect(voice(d, t.karan)?.tagIDs == [], "\(d.name)") }
            #expect(try await server(t, t.karan).fields["tagIDs"] == .strings([SyncSchema.noTagsMarker]))
            #expect(t.a.count(Folder.self) == 1)   // the tag itself stays
            expectConverged(t.devices)
        }

        @Test func deletingATagReachesTheOtherDevicesVoices() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setVoiceTags(profileID: t.liam, tagIDs: Set(ids))
            try t.a.store.addTag(ids[0], toVoice: t.karan)
            try t.a.store.addTag(ids[0], toRecording: t.r1)
            await t.settleBoth()
            try t.b.store.deleteTag(id: ids[0])
            await t.settleBoth()
            expectVoiceTags(t, t.liam, [ids[1]])
            expectVoiceTags(t, t.karan, [])
            for d in t.devices {
                #expect(d.count(VoiceProfile.self) == 2, "\(d.name)")
                #expect(d.recording(t.r1)?.tagIDSet.isEmpty == true, "\(d.name)")
                #expect(try d.context.fetch(FetchDescriptor<Folder>()).map(\.id) == [ids[1]], "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// A delete meeting a concurrent add of the same tag to a voice elsewhere: the device that added it strips it
        /// when the delete arrives, and the stripped list reaches the device that deleted it.
        @Test func aTagDeletedWhileTheOtherDeviceAddsItToAVoiceIsGoneEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.addTag(ids[1], toVoice: t.karan)
            await t.settleBoth()
            try t.a.store.deleteTag(id: ids[0])
            try t.b.store.addTag(ids[0], toVoice: t.karan)
            try t.b.store.addTag(ids[0], toVoice: t.liam)
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()
            await t.settleBoth()
            expectVoiceTags(t, t.karan, [ids[1]])
            expectVoiceTags(t, t.liam, [])
            expectConverged(t.devices)
        }

        @Test func renamingATagRenamesItOnEveryVoice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toVoice: t.karan)
            await t.settleBoth()
            try t.b.store.renameTag(id: work, name: "Clients")
            await t.settleBoth()
            for d in t.devices {
                #expect(voice(d, t.karan)?.tags(resolvingIn: try d.store.tagIndex()).map(\.name) == ["Clients"], "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// Renaming a tag onto another tag's name merges them on that device; the other device gets the delete and the
        /// rewritten voice lists.
        @Test func aRenameOntoATakenNameMovesVoicesEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.addTag(ids[1], toVoice: t.liam)
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: Set(ids))
            await t.settleBoth()
            try t.b.store.renameTag(id: ids[1], name: "work")
            await t.settleBoth()
            expectVoiceTags(t, t.liam, [ids[0]])
            expectVoiceTags(t, t.karan, [ids[0]])
            expectConverged(t.devices)
        }

        /// The same name made on both devices before they meet: the repair merges the tags into the oldest on every
        /// device, and every voice's list swaps the loser for the survivor.
        @Test func sameNameTagsMergeAndVoicesFollowTheSurvivor() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let older = try tags(["Work"], on: t.a)[0]
            let newer = try tags(["work ", "Ideas"], on: t.b)
            try t.a.store.addTag(older, toVoice: t.karan)
            try t.b.store.setVoiceTags(profileID: t.liam, tagIDs: Set(newer))
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()
            await t.settleBoth()
            expectVoiceTags(t, t.karan, [older])
            expectVoiceTags(t, t.liam, [older, newer[1]])
            expectConverged(t.devices)
        }

        /// 0.7.0 merges two same-name tags with its recordings only. The device that gave a voice the losing tag moves
        /// the voice to the survivor when the delete arrives, instead of dropping the tag. A is made to behave as
        /// 0.7.0 by never receiving `tagIDs`.
        @Test func aSameNameMergeByAnOlderBuildMovesVoicesToTheSurvivor() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            await t.a.transport.dropFields(["tagIDs"])
            let older = try tags(["Clients"], on: t.a)[0]
            let newer = try tags(["Clients"], on: t.b)[0]
            try t.b.store.addTag(newer, toVoice: t.karan)
            await t.b.sync.flushAndEnqueue()
            try await t.b.transport.sendChanges()   // before B fetches A's tag
            await t.a.sync.syncNow()
            await t.settleBoth()
            #expect(voice(t.b, t.karan)?.tagIDSet == [older])
            #expect(try await server(t, t.karan).fields["tagIDs"] == wire([older]))
        }

        /// A voice forgotten on one device while another gives it its first tag stays forgotten: the forced create
        /// that goes through is deleted again.
        @Test func aFirstVoiceTagNeverBringsBackAForgottenVoice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            await t.settleBoth()
            try t.a.store.forgetProfile(t.karan)
            await t.a.sync.syncNow()
            try t.b.store.addTag(work, toVoice: t.karan)
            await t.b.sync.flushAndEnqueue()
            try await t.b.transport.sendChanges()   // before B fetches the delete
            #expect(voice(t.b, t.karan) == nil)
            await t.settleBoth()
            for d in t.devices { #expect(voice(d, t.karan) == nil, "\(d.name)") }
            #expect(await t.cloud.record(account: Self.account, recordName: recordName(t.karan)) == nil)
            expectConverged(t.devices)
        }

        /// Merging two people on one device: the other device sees one voice carrying both people's tags.
        @Test func mergingTwoPeopleKeepsBothTagsEverywhere() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.addTag(ids[0], toVoice: t.karan)
            try t.a.store.addTag(ids[1], toVoice: t.liam)
            await t.settleBoth()
            try t.b.store.mergeProfiles(source: t.karan, into: t.liam)
            await t.settleBoth()
            expectVoiceTags(t, t.liam, Set(ids))
            for d in t.devices { #expect(voice(d, t.karan) == nil, "\(d.name)") }
            expectConverged(t.devices)
        }

        // MARK: Older builds (0.7.0, V10)

        /// 0.7.0 re-saving a voice (a rename) never sends `tagIDs`, so the server keeps the list and no device loses a
        /// tag; the name arrives.
        @Test func anOlderBuildResavingTheVoiceNeverClearsItsTags() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: Set(ids))
            await t.settleBoth()
            let record = try await server(t, t.karan)
            var fields = record.fields
            fields.removeValue(forKey: "tagIDs")
            fields["name"] = .string("Karan S")
            await t.cloud.injectUpdate(account: Self.account, SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            for d in t.devices { #expect(voice(d, t.karan)?.name == "Karan S", "\(d.name)") }
            #expect(try await server(t, t.karan).fields["tagIDs"] == wire(ids))
            expectConverged(t.devices)
        }

        /// A record without the field at all (0.7.0 creating it from scratch, as after re-joining) is unknown, never a
        /// clear: a device that holds the list keeps it and sends it back.
        @Test func aRecordWithoutTheFieldNeverClearsAVoicesList() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: Set(ids))
            await t.settleBoth()
            let record = try await server(t, t.karan)
            var fields = record.fields
            fields.removeValue(forKey: "tagIDs")
            fields["colourSlot"] = .int(4)
            await t.cloud.inject(account: Self.account, SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            for d in t.devices { #expect(voice(d, t.karan)?.colourSlot == 4, "\(d.name)") }
            #expect(try await server(t, t.karan).fields["tagIDs"] == wire(ids))
            expectConverged(t.devices)
        }

        /// B fetched Karan on 0.7.0 (no list, a base without the `tags` group) and then upgraded. Its edits of other
        /// fields never clear the server's list (nil is never sent), and its first tag edit goes out as a create, meets
        /// the server's copy and unites with the tags other devices gave the voice.
        @Test func aStaleUpgradedDevicesFirstVoiceTagEditKeepsTheOtherDevicesTags() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home", "Ideas"], on: t.a)
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: [ids[0], ids[1]])
            await t.settleBoth()
            try makeStale(t.b, t.karan)
            try t.b.store.setProfileColour(profileID: t.karan, slot: 3)
            await t.b.sync.syncNow()
            #expect(try await server(t, t.karan).fields["tagIDs"] == wire([ids[0], ids[1]]))
            try makeStale(t.b, t.karan)
            try t.b.store.addTag(ids[2], toVoice: t.karan)
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            for d in t.devices { #expect(voice(d, t.karan)?.colourSlot == 3, "\(d.name)") }
            expectConverged(t.devices)
        }

        /// A V10 build fetched the voice and dropped its `tagIDs`, with a base that agrees with the server, so no later
        /// fetch brings them. After the update, the `"profiles.v11"` catch-up refetches every voice once and applies
        /// the lists; nothing is sent, and it never runs again.
        @Test func theV11CatchUpBringsTheVoiceTagsAnOlderBuildDropped() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            await t.settleBoth()
            await t.b.transport.dropFields(["tagIDs"])
            try t.a.store.setVoiceTags(profileID: t.karan, tagIDs: Set(ids))
            await t.settleBoth()
            await t.b.transport.dropFields([])
            #expect(voice(t.b, t.karan)?.tagIDs == nil)
            #expect(t.b.pending == 0)

            // A later fetch does not bring them: nothing changed on the server.
            await t.b.sync.syncNow()
            #expect(voice(t.b, t.karan)?.tagIDs == nil)

            // B updates to V11: its account row has every catch-up but the new one.
            #expect(SyncCoordinator.catchUps.contains(SyncCoordinator.CatchUp.profilesV11))
            t.b.sync.account.catchUpsDone = (t.b.sync.account.catchUpsDone ?? [])
                .filter { $0 != SyncCoordinator.CatchUp.profilesV11 }
            try t.b.context.save()
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == 1)
            expectVoiceTags(t, t.karan, Set(ids))
            // As a set: "profiles.v12" was done already, so "profiles.v11" is written after it here.
            #expect(Set(t.b.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectConverged(t.devices)

            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)
        }

        // MARK: Switch and missing tags

        /// Tags given to a voice on a device with sync off unite with the tags given elsewhere meanwhile.
        @Test func voiceTagsAddedWhileSyncIsOffUniteWhenItIsOnAgain() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let ids = try tags(["Work", "Home"], on: t.a)
            await t.settleBoth()
            try await t.b.sync.disable(removeCloudCopy: false)
            try t.b.store.addTag(ids[1], toVoice: t.karan)
            try t.a.store.addTag(ids[0], toVoice: t.karan)
            await t.a.sync.syncNow()
            await t.b.sync.enable()
            await t.settleBoth()
            expectVoiceTags(t, t.karan, Set(ids))
            expectConverged(t.devices)
        }

        /// A tag id whose tag never arrives is kept on the voice and noted, then dropped after `unresolvedLinkLifetime`,
        /// as on a recording.
        @Test func aTagThatNeverArrivesIsDroppedFromTheVoiceAfterTheLinkLifetime() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try tags(["Work"], on: t.a)[0]
            try t.a.store.addTag(work, toVoice: t.karan)
            await t.settleBoth()
            let ghost = UUID()
            let record = try await server(t, t.karan)
            var fields = record.fields
            fields["tagIDs"] = .uuids([work, ghost])
            await t.cloud.injectUpdate(account: Self.account, SyncRecord(id: record.id, fields: fields))
            await t.settleBoth()
            for d in t.devices {
                #expect(voice(d, t.karan)?.tagIDSet == [work, ghost], "\(d.name)")
                #expect(voice(d, t.karan)?.tags(resolvingIn: try d.store.tagIndex()).map(\.id) == [work], "\(d.name)")
                let row = d.stateRow(SyncRecordID(type: .profile, entityID: t.karan))
                #expect(row?.unresolvedLinks[LibraryStore.missingTagsKey] == ghost.uuidString, "\(d.name)")
            }
            t.a.clock.advance(RemoteApplier.unresolvedLinkLifetime + 60)
            await t.settleBoth()
            await t.settleBoth()
            expectVoiceTags(t, t.karan, [work])
            for d in t.devices {
                #expect(d.stateRow(SyncRecordID(type: .profile, entityID: t.karan))?.unresolvedLinks.isEmpty == true, "\(d.name)")
            }
            #expect(try await server(t, t.karan).fields["tagIDs"] == .uuids([work]))
            expectConverged(t.devices)
        }
    }
}
